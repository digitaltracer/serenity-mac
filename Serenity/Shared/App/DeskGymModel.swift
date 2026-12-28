import SwiftUI

/// What is open and being changed in Routines and Gym on the Mac's pages.
@MainActor
final class DeskGymModel: ObservableObject {
  enum Face: String, CaseIterable { case now, plan, lift, past }

  /// What the list of exercises over the page is for.
  enum Picking: Equatable {
    /// One in another's place, for tonight or in the plan.
    case tonight(PlannedExercise), plan(PlannedExercise)
    case past
  }

  struct Drag: Equatable {
    let picked: PickedExercise
    /// The planned one that moves; nil for one from the list.
    var from: String?
    var place: CGPoint
    /// Where it would go; nil outside the session.
    var at: Int?
  }

  /// The workout that is open; nil shows all routines.
  @Published var routineId: String?
  @Published var face = Face.now
  /// The check-off routine that is open in its row.
  @Published var row: String?
  @Published var newName: String?
  @Published var showsArchived = false

  // Tonight
  @Published var open: String?
  /// Sets changed or ticked here. The ticked ones are stored at once, in order; which box was ticked stays here.
  @Published var changed: [String: GymTonight] = [:]
  private var changedFor = ""
  /// A session chosen for today in place of the next one.
  @Published var sessionId: String?

  // The plan, or a new workout while it is made
  @Published var draft: GymPlanDraft?
  @Published var renames: Naming?
  @Published var look: PickedExercise?
  @Published var drag: Drag?
  /// The list of exercises was opened under its box.
  @Published var finds = false
  /// With nothing in the session, adding is all there is to do.
  var showsLibrary: Bool { finds || isSessionEmpty }
  private var isSessionEmpty: Bool { draft?.session.exercises.isEmpty != false }
  /// What a new workout began as, to know whether there is something to lose.
  private(set) var made: GymPlanDraft?
  enum Naming: Equatable { case workout, session }

  // Progress and workouts
  @Published var lift: WorkoutExerciseKey?
  @Published var past: String?
  @Published var correction: WorkoutCorrection?

  // Over the page
  @Published var picking: Picking?
  @Published var target: GymDetailTarget?

  var frames: [String: CGRect] = [:]
  private var pointing: Task<Void, Never>?
  private var saving: Task<Void, Never>?
  private var waiting = 0
  private var keeping: Task<Void, Never>?
  private var unkept = 0
  /// The routine's mark from before the first tick, for when that is taken back.
  private var mark: (id: String, was: RoutineCheckEntity?)?

  var isMaking: Bool { draft != nil && draft?.routineId == nil }

  func enter(_ id: String, _ face: Face = .now) {
    leave()
    routineId = id
    self.face = face
  }

  /// Back to all routines.
  func leave() {
    routineId = nil
    face = .now
    settle()
    draft = nil
    sessionId = nil
    row = nil
    newName = nil
  }

  func turn(to next: Face) {
    face = next
    settle()
  }

  private func settle() {
    pointing?.cancel()
    (open, look, renames, lift, past, correction, picking, target, drag) = (nil, nil, nil, nil, nil, nil, nil, nil, nil)
    frames = [:]
    finds = false
  }

  /// Lets go of the innermost thing. False when there was none.
  func escape() -> Bool {
    if target != nil { target = nil } else if picking != nil { picking = nil } else if drag != nil { drag = nil } else if renames != nil { renames = nil } else if finds, !isSessionEmpty { closeLibrary() } else if correction != nil { correction = nil } else if newName != nil { newName = nil } else if row != nil { row = nil } else { return false }
    return true
  }

  // MARK: Tonight

  func session(_ appState: AppState) -> WorkoutSession? {
    guard let routineId else { return nil }
    let today = appState.todayWorkout(routineId: routineId)
    guard today?.hasSets != true, let chosen = appState.routine(id: routineId)?.plan?.session(id: sessionId) else { return appState.sessionToday(routineId: routineId) }
    return WorkoutLogic.session(chosen, on: today)
  }

  func tonight(_ appState: AppState, trusting: Bool = false) -> [GymTonight] {
    guard let routineId else { return [] }
    let session = session(appState)
    let list = GymTonight.list(session, today: appState.todayWorkout(routineId: routineId), history: appState.workouts, day: appState.workoutDayKey())
    guard changedFor == key(appState, session) else { return list }
    return list.map { item in
      // Sets logged elsewhere meanwhile, as on the iPhone, win.
      guard let mine = changed[item.id], trusting || unkept > 0 || mine.ticked == item.ticked, mine.exercise.isSameExercise(libraryId: item.exercise.libraryId, name: item.exercise.name) else { return item }
      return mine
    }
  }

  private func key(_ appState: AppState, _ session: WorkoutSession?) -> String { "\(routineId ?? "") \(appState.workoutDayKey()) \(session?.id ?? "")" }

  func change(_ item: GymTonight, in appState: AppState) {
    let now = key(appState, session(appState))
    if changedFor != now { (changed, changedFor) = ([:], now) }
    let hadTicks = tonight(appState).first { $0.id == item.id }?.ticked ?? []
    changed[item.id] = item
    if item.ticked != hadTicks { keepTicks(appState) }
  }

  /// One after the other, so that fast clicks all count.
  private func keepTicks(_ appState: AppState) {
    guard let routineId else { return }
    let list = tonight(appState, trusting: true), sessionId = session(appState)?.id, check = RoutineCheckEntity.id(routineId: routineId, day: appState.workoutDayKey())
    unkept += 1
    keeping = Task { [keeping] in
      await keeping?.value
      let had = appState.todayWorkout(routineId: routineId)?.hasSets == true, was = appState.routineChecks.first { $0.id == check }
      await appState.keepTicks(list, routineId: routineId, sessionId: sessionId)
      let has = appState.todayWorkout(routineId: routineId)?.hasSets == true
      if has, !had, was?.status != .done { mark = (check, was) }
      if had, !has, let mark, mark.id == check {
        self.mark = nil
        await appState.putBackCheck(mark.was, id: check)
      }
      unkept -= 1
    }
  }

  func log(_ list: [GymTonight], sessionId: String?, in appState: AppState) async {
    guard let routineId else { return }
    await keeping?.value
    await appState.logTonight(list, routineId: routineId, sessionId: sessionId)
    changed = [:]
    mark = nil
  }

  func tick(_ at: Int, of item: GymTonight, in appState: AppState) {
    var item = item
    item.sets[at].isDone.toggle()
    change(item, in: appState)
    if item.done == item.sets.count, let next = tonight(appState).first(where: { $0.done < $0.sets.count }) { open = next.id }
  }

  // MARK: The plan

  /// The draft follows the stored plan, and keeps the session and exercise that are open.
  func follow(_ appState: AppState) {
    guard waiting == 0, !isMaking, let routineId, let routine = appState.routine(id: routineId) else { return }
    let fresh = GymPlanDraft(routine: routine, sessionId: draft?.sessionId ?? session(appState)?.id, exerciseId: draft?.exerciseId)
    if draft?.isSame(as: fresh) != true || draft?.routineId != routineId { draft = fresh }
    // Tonight follows the plan until a set is ticked.
    if !changed.values.contains(where: { $0.done > 0 }) { changed = [:] }
  }

  /// Every change to a plan goes through here: stored at once for a workout that exists, held back for a new one.
  func edit(_ appState: AppState, _ message: String? = nil, _ change: (inout GymPlanDraft) -> Void) {
    guard var next = draft, let was = draft else { return }
    change(&next)
    guard next != was else { return }
    draft = next
    guard !next.isSame(as: was) else { return }
    if next.routineId != nil {
      // One after the other, and the page waits for the last, so that fast clicks all count.
      waiting += 1
      saving = Task { [saving] in
        await saving?.value
        await appState.keep(next, message: message)
        waiting -= 1
        follow(appState)
      }
    } else if let message {
      appState.offerUndo(message) { [weak self] in if self?.isMaking == true { self?.draft = was } }
    }
  }

  func make() {
    leave()
    draft = GymPlanDraft(name: "")
    made = draft
  }

  func start(from starter: WorkoutStarter, in appState: AppState) {
    guard let was = draft, was.starter != starter || !was.sessions.elementsEqual(made?.sessions ?? []) else { return }
    let isChanged = was.sessions != made?.sessions
    var next = was
    next.start(from: starter)
    look = nil
    renames = nil
    finds = false
    draft = next
    made = next
    made?.title = ""
    if isChanged { appState.offerUndo("Your changes were replaced") { [weak self] in if self?.isMaking == true { self?.draft = was } } }
  }

  func cancelMaking(_ appState: AppState) {
    let was = draft, isChanged = was.map { new in !(made.map { new.isSame(as: $0) } ?? true) } ?? false
    leave()
    if isChanged { appState.offerUndo("Not created") { [weak self, weak appState] in appState?.setSection(.routines); self?.leave(); self?.draft = was } }
  }

  /// Routines in the sidebar always means all of them.
  func toRoutines(_ appState: AppState) { if isMaking { cancelMaking(appState) } else { leave() } }

  /// Pointing at an exercise for a moment shows it.
  func point(at picked: PickedExercise) {
    pointing?.cancel()
    guard drag == nil, look != picked else { return }
    pointing = Task { [weak self] in
      try? await Task.sleep(for: .milliseconds(110))
      guard !Task.isCancelled else { return }
      self?.look = picked
    }
  }

  func openLibrary() { withAnimation(SerenityLook.Motion.ease(0.3)) { finds = true } }

  /// Back to the plan, and the body to the exercise that is open in it.
  func closeLibrary() {
    pointing?.cancel()
    withAnimation(SerenityLook.Motion.ease(0.3)) { (finds, look) = (false, nil) }
  }

  func unpoint() { pointing?.cancel() }

  // MARK: Dragging

  func dragged(_ picked: PickedExercise, from: String?, to place: CGPoint) {
    let rows = (draft?.session.exercises ?? []).filter { $0.id != from }.compactMap { exercise in frames[exercise.id] }
    var at: Int?
    if let list = frames["list"], list.insetBy(dx: -20, dy: -40).contains(place) { at = rows.firstIndex { place.y < $0.midY } ?? rows.count }
    drag = Drag(picked: picked, from: from, place: place, at: at)
  }

  func drop(_ appState: AppState) {
    guard let drag else { return }
    self.drag = nil
    guard let at = drag.at, let draft else { return }
    if let from = drag.from {
      guard draft.session.exercises.firstIndex(where: { $0.id == from }) != at else { return }
      edit(appState, "New order") { $0.place(from, at: at) }
    } else {
      add(drag.picked, at: at, in: appState)
    }
  }

  func add(_ picked: PickedExercise, at: Int? = nil, in appState: AppState) {
    guard let draft, draft.planned(WorkoutExerciseKey(libraryId: picked.libraryId, name: picked.name)) == nil else { return }
    let weight = GymPlan.lastWeight(WorkoutExerciseKey(libraryId: picked.libraryId, name: picked.name), before: "9999", in: appState.workouts)
    look = picked
    // Several are added in a row, also from an empty session.
    finds = true
    edit(appState, "\(picked.name) is in \(draft.session.name)") { draft in
      draft.toggle(picked, weight: weight)
      if let at, let id = draft.exerciseId { draft.place(id, at: at) }
    }
  }
}

extension GymPlanDraft {
  /// Puts an exercise at a place among the others.
  mutating func place(_ id: String, at: Int) {
    guard let from = session.exercises.firstIndex(where: { $0.id == id }), from != at else { return }
    let others = session.exercises.filter { $0.id != id }
    if at >= others.count {
      if let last = others.last, from != others.count { move(id, to: last.id) }
    } else if from < at {
      // Moving down, it lands behind the one before that place.
      move(id, to: others[at - 1].id)
    } else {
      move(id, to: others[at].id)
    }
  }
}
