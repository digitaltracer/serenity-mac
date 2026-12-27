#if os(iOS)
import SwiftUI

/// What a Start or Resume button asks for.
enum PhoneWorkoutRequest: Identifiable, Equatable {
  case pick(routineId: String)
  case open(workoutId: String)

  var id: String {
    switch self {
    case .pick(let id): return "pick-\(id)"
    case .open(let id): return "open-\(id)"
    }
  }
}

private struct PhoneWorkoutLauncher: ViewModifier {
  @EnvironmentObject private var appState: AppState
  @Binding var request: PhoneWorkoutRequest?

  func body(content: Content) -> some View {
    content.fullScreenCover(item: $request) { item in
      if let routineId = routineId(item) {
        PhoneGymView(routineId: routineId, request: item, close: { request = nil })
          .environmentObject(appState)
          .environment(\.serenityCompactLayout, true)
      } else {
        Color.clear.onAppear { request = nil }
      }
    }
  }

  private func routineId(_ item: PhoneWorkoutRequest) -> String? {
    switch item {
    case .pick(let id): id
    case .open(let id): appState.workouts.first { $0.id == id }?.routineId
    }
  }
}

extension View {
  /// Opens Gym over this view for its Start buttons.
  func phoneWorkoutLauncher(_ request: Binding<PhoneWorkoutRequest?>) -> some View {
    modifier(PhoneWorkoutLauncher(request: request))
  }
}

extension AppState {
  /// Start goes to the day's session; a workout already under way today opens straight away.
  func phoneWorkoutRequest(routineId: String, now: Date = Date()) -> PhoneWorkoutRequest {
    if let workout = todayWorkout(routineId: routineId, now: now), workout.hasSets, !workout.isFinished {
      return .open(workoutId: workout.id)
    }
    return .pick(routineId: routineId)
  }
}

// MARK: - Training

extension PhoneGymView {
  static let restSeconds = 90.0

  var currentExercise: LoggedExercise? {
    let list = training?.log.exercises ?? []
    return list.first { $0.id == model.exerciseId } ?? list.first { !$0.isComplete } ?? list.last
  }

  func startWorkout(_ session: WorkoutSession?, at plannedId: String?) {
    guard let routineId else { return }
    let unticked = appState.routineSummaries().first { $0.routine.id == routineId }?.today != .done
    Task {
      if let session { await flushWeights(routineId, session.id) }
      guard let workout = await appState.startWorkout(routineId: routineId, sessionId: session?.id) else { return }
      model.startedUnticked = unticked && !workout.hasSets
      open(workout, at: plannedId)
      if workout.log.exercises.isEmpty { showsWorkoutList = true }
    }
  }

  private func flushWeights(_ routineId: String, _ sessionId: String) async {
    let weights = model.weights
    guard !weights.isEmpty else { return }
    await appState.updateSession(routineId: routineId, sessionId: sessionId) { session in
      for i in session.exercises.indices { if let kg = weights[session.exercises[i].id] { session.exercises[i].weight = kg } }
    }
    model.weights = [:]
  }

  func open(_ workout: WorkoutEntity, at plannedId: String? = nil) {
    let list = workout.log.exercises
    model.openID = nil
    model.peeked = nil
    model.restEnds = nil
    model.lastLogged = nil
    model.exerciseId = (list.first { $0.plannedId == plannedId && plannedId != nil } ?? list.first { !$0.isComplete } ?? list.last)?.id
    withAnimation(moving(SerenityLook.Motion.ease(0.6))) { model.mode = .workout(workout.id) }
    fillIn()
  }

  /// The next set, ready to be changed.
  func fillIn() {
    guard let workout = training, let exercise = currentExercise else { return }
    model.draft = appState.draftSet(workout: workout, exerciseId: exercise.id) ?? LoggedSet(weight: 0, reps: exercise.targetReps)
  }

  /// Leaves the workout as it is; it can be taken up again from Gym or Today.
  func leaveWorkout() {
    if let workout = training, !workout.hasSets, health.numbers(for: workout) == nil { Task { await appState.deleteWorkout(id: workout.id) } }
    if let close { return close() }
    backToPage()
  }

  func backToPage() {
    model.restEnds = nil
    withAnimation(moving(SerenityLook.Motion.ease(0.6))) {
      model.mode = .page
      model.face = .now
    }
  }

  private func finishSet() {
    guard let workout = training, let exercise = currentExercise else { return }
    PhoneHaptics.success()
    let set = model.draft, id = exercise.id
    Task {
      await appState.logSet(workoutId: workout.id, exerciseId: id, set: set)
      model.lastLogged = id
      guard let now = training else { return }
      let list = now.log.exercises, at = list.firstIndex { $0.id == id } ?? 0
      let next = list[at].isComplete ? (list[(at + 1)...] + list[..<at]).first { !$0.isComplete } : list[at]
      guard let next else { return endWorkout() }
      withAnimation(moving(SerenityLook.Motion.swapIn)) {
        model.exerciseId = next.id
        model.restEnds = Date().addingTimeInterval(Self.restSeconds)
      }
      fillIn()
    }
  }

  func endWorkout() {
    guard let workout = training else { return }
    model.restEnds = nil
    guard workout.hasSets || health.numbers(for: workout) != nil else { return leaveWorkout() }
    keepsChanges = false
    model.lastLogged = nil
    withAnimation(moving(SerenityLook.Motion.ease(0.6))) { model.mode = .summary(workout.id) }
    Task { await health.refresh(appState: appState) }
  }

  private func endRest() {
    guard model.restEnds != nil else { return }
    withAnimation(moving(SerenityLook.Motion.swapIn)) { model.restEnds = nil }
  }

  // MARK: What it says

  @ViewBuilder
  var workoutFigure: some View {
    if let ends = model.restEnds {
      TimelineView(.periodic(from: .now, by: 1)) { time in
        let left = max(0, Int(ends.timeIntervalSince(time.date).rounded(.up)))
        LandscapeFigure([.init(number: "\(left / 60):\(String(format: "%02d", left % 60))")])
          .accessibilityLabel("\(left) seconds of rest left")
      }
      .task(id: ends) {
        try? await Task.sleep(for: .seconds(max(0, ends.timeIntervalSinceNow)))
        guard !Task.isCancelled, model.restEnds == ends else { return }
        PhoneHaptics.warning()
        endRest()
      }
    } else {
      Button { typesNumbers = true } label: {
        LandscapeFigure((model.draft.weight > 0 || takesWeight(currentExercise?.libraryId) ? [.init(number: WorkoutFormat.weight(model.draft.weight), unit: "kg")] : []) + [.init(number: "\(model.draft.reps)", unit: model.draft.reps == 1 ? "rep" : "reps")])
          .minimumScaleFactor(0.7)
          .contentShape(Rectangle())
      }
      .buttonStyle(.plain)
      .accessibilityHint("Type the numbers")
      .disabled(currentExercise == nil)
      .modifier(GymNumbersAlert(isPresented: $typesNumbers, draft: $model.draft))
    }
  }

  var workoutLine: String {
    guard let exercise = currentExercise else { return "Add the first exercise" }
    let set = "set \(exercise.sets.count + 1) of \(max(exercise.targetSets, exercise.sets.count + 1))"
    return model.restEnds == nil ? "\(exercise.name), \(set)" : "Rest, then \(exercise.name.lowercased()), \(set)"
  }

  /// One mark for each set of this exercise.
  var setMarks: some View {
    let done = currentExercise?.sets.count ?? 0, count = currentExercise.map { max($0.targetSets, done + 1) } ?? 0
    return HStack(spacing: 5) {
      ForEach(0..<count, id: \.self) { i in
        Capsule().fill(i < done ? Color.white : i == done && model.restEnds == nil ? Color(red: 0.941, green: 0.541, blue: 0.322) : Color.white.opacity(0.22)).frame(height: 4)
      }
    }
    .frame(width: 180)
    .animation(moving(.easeOut(duration: 0.4)), value: done)
    .accessibilityHidden(true)
  }

  func workoutControls(_ workout: WorkoutEntity) -> some View {
    let exercise = currentExercise, isResting = model.restEnds != nil
    return VStack(spacing: 16) {
      if exercise != nil, !isResting {
        HStack(spacing: 8) {
          if !workout.hasSets, health.numbers(for: workout) == nil, appState.lastOfSession(for: workout) != nil {
            Button {
              Task {
                await appState.logAllSameAsLast(workoutId: workout.id)
                endWorkout()
              }
            } label: {
              Text("Same as\nlast time").look(PhoneText.detail).multilineTextAlignment(.leading).opacity(0.75).frame(maxWidth: .infinity, minHeight: 48, alignment: .leading).contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityLabel("Log it all the same as last time")
          } else {
            pulse(workout)
          }
          if takesWeight(exercise?.libraryId) || model.draft.weight > 0 {
            PhoneStepper(less: "Less weight", more: "More weight", step: { way in model.draft.weight = max(0, model.draft.weight + Double(way) * weightStep(workout)) }) { Text("kg").font(.system(size: 14)).opacity(0.8).fixedSize().frame(minWidth: 30) }
          }
          PhoneStepper(less: "Fewer reps", more: "More reps", step: { way in model.draft.reps = max(1, model.draft.reps + way) }) { Text("reps").font(.system(size: 14)).opacity(0.8).fixedSize().frame(minWidth: 30) }
        }
        .transition(.opacity)
      } else if isResting {
        HStack { pulse(workout) }.frame(minHeight: 48).transition(.opacity)
      }
      HStack(spacing: 10) {
        if exercise == nil {
          wide("Add an exercise", filled: true) { showsWorkoutList = true }
        } else if isResting {
          wide("Start next set", filled: true) { endRest() }
        } else {
          wide("Set done", filled: true) { finishSet() }
        }
        wide("End", filled: false) { endWorkout() }.frame(maxWidth: 148)
      }
    }
    .foregroundStyle(.white)
    .sheet(isPresented: $showsWorkoutList) {
      GymWorkoutList(workoutId: workout.id, model: model, showDetail: { target in
        showsWorkoutList = false
        detail = target
      }, chosen: { id in
        model.exerciseId = id
        model.restEnds = nil
        fillIn()
      })
      .environmentObject(appState)
      .presentationDetents([.medium, .large])
      .presentationDragIndicator(.visible)
    }
  }

  private func weightStep(_ workout: WorkoutEntity) -> Double {
    appState.routine(id: workout.routineId)?.plan?.sessions.flatMap(\.exercises).first { $0.id == currentExercise?.plannedId }?.weightStep ?? PlannedExercise.defaultWeightStep
  }

  /// The heart rate when Health has one, else what has been lifted so far.
  private func pulse(_ workout: WorkoutEntity) -> some View {
    let bpm = health.numbers(for: workout)?.averageHeartRate, lifted = GymPlan.lifted(GymPlan.kilos(workout))
    return HStack(alignment: .firstTextBaseline, spacing: 6) {
      if let bpm {
        Image(systemName: "heart.fill").font(.system(size: 17)).foregroundStyle(Color(red: 0.941, green: 0.541, blue: 0.322)).alignmentGuide(.firstTextBaseline) { $0[.bottom] - 2 }
        Text(verbatim: "\(Int(bpm.rounded()))").font(.system(size: 30, weight: .light)).tracking(-1.2).monospacedDigit()
      } else if workout.hasSets, GymPlan.kilos(workout) > 0 {
        Text(verbatim: lifted.number).font(.system(size: 30, weight: .light)).tracking(-1.2).monospacedDigit().contentTransition(.numericText())
        Text("\(lifted.unit) lifted").look(PhoneText.tileUnit).opacity(0.7)
      }
    }
    .lineLimit(1)
    .minimumScaleFactor(0.7)
    .frame(maxWidth: .infinity, alignment: .leading)
    .accessibilityElement(children: .combine)
  }

  private func wide(_ name: String, filled: Bool, _ action: @escaping () -> Void) -> some View {
    Button(action: action) {
      Text(name).look(PhoneText.row).lineLimit(1).minimumScaleFactor(0.8)
        .foregroundStyle(filled ? Color(red: 0.098, green: 0.094, blue: 0.086) : .white)
        .frame(maxWidth: .infinity, minHeight: 62)
        .background(filled ? Color(red: 0.965, green: 0.957, blue: 0.937) : .white.opacity(0.14), in: Capsule())
        .contentShape(Capsule())
    }
    .buttonStyle(.plain)
  }

  // MARK: Summary

  func summary(_ workout: WorkoutEntity) -> some View {
    let lifted = GymPlan.lifted(GymPlan.kilos(workout)), numbers = health.numbers(for: workout), logged = workout.log.exercises.filter { !$0.sets.isEmpty }
    let session = appState.routine(id: workout.routineId)?.plan?.session(id: workout.sessionId), changes = session.map { WorkoutLogic.changes(in: workout, against: $0) } ?? []
    return VStack(alignment: .leading, spacing: 0) {
      HStack(alignment: .top, spacing: 0) {
        total("\(workout.loggedSetCount)", nil, workout.loggedSetCount == 1 ? "set" : "sets")
        if GymPlan.kilos(workout) > 0 { total(lifted.number, lifted.unit, "lifted") } else { total("\(logged.reduce(0) { $0 + $1.sets.reduce(0) { $0 + $1.reps } })", nil, "reps") }
        if let bpm = numbers?.averageHeartRate { total("\(Int(bpm.rounded()))", nil, "heart rate") } else { total("\(logged.count)", nil, logged.count == 1 ? "exercise" : "exercises") }
      }
      .padding(.horizontal, 8)
      .padding(.top, 8)
      .padding(.bottom, 14)
      ForEach(logged) { exercise in exerciseRow(exercise, in: workout) }
      if let session, !changes.isEmpty {
        VStack(alignment: .leading, spacing: 6) {
          Text("Keep today's change in \(session.name)?").look(PhoneText.row).foregroundStyle(PhoneLook.ink)
          Text(describe(changes)).look(PhoneText.detail).foregroundStyle(PhoneLook.dim).fixedSize(horizontal: false, vertical: true)
          PhoneChoices(choices: [("Just today", false), ("Change \(session.name)", true)], selected: keepsChanges, edge: 16) { keepsChanges = $0 }.padding(.horizontal, -8)
        }
        .padding(.horizontal, 8)
        .padding(.top, 14)
      }
      HStack(spacing: 6) {
        Button("Keep workout") { keep(workout) }.buttonStyle(PhoneGoStyle(wide: true))
        Button("Discard") { discard(workout) }.buttonStyle(PhoneGoStyle(quiet: true, wide: true))
      }
      .padding(.top, 14)
      if let numbers { GymHeart(numbers: numbers).padding(.horizontal, 8).padding(.top, 26) }
    }
  }

  private func total(_ number: String, _ unit: String?, _ name: String) -> some View {
    VStack(alignment: .leading, spacing: 0) {
      HStack(alignment: .firstTextBaseline, spacing: 3) {
        Text(verbatim: number).look(SerenityLook.TextStyle(size: 38, weight: .light, tracking: -0.04, scalesWith: .title, growth: 1.3)).monospacedDigit()
        if let unit { Text(unit).look(SerenityLook.TextStyle(size: 18, scalesWith: .body, growth: 1.3)) }
      }
      .foregroundStyle(PhoneLook.ink)
      Text(name).look(PhoneText.detail).foregroundStyle(PhoneLook.dim)
    }
    .lineLimit(1)
    .minimumScaleFactor(0.7)
    .frame(maxWidth: .infinity, alignment: .leading)
    .accessibilityElement(children: .combine)
  }

  /// "Squat, 6, 6, 5 reps. Up 2.5 kg" and the heaviest set.
  func exerciseRow(_ exercise: LoggedExercise, in workout: WorkoutEntity) -> some View {
    let reps = exercise.sets.map { String($0.reps) }.joined(separator: ", ") + " reps", top = exercise.heaviestSet?.weight ?? 0
    let best = past.filter { $0.id != workout.id && $0.day < workout.day }.flatMap(\.log.exercises).filter { $0.key == exercise.key }.flatMap(\.sets).map(\.weight).max() ?? 0
    let progress = top > best && best > 0 ? "Heaviest yet" : WorkoutFormat.progress(WorkoutLogic.progress(of: exercise, day: workout.day, history: appState.workouts)).map { $0.prefix(1).uppercased() + $0.dropFirst() }
    return PhoneFaceRow(title: exercise.name, note: [reps, progress].compactMap { $0 }.joined(separator: ". "), open: { detail = GymDetailTarget(libraryId: exercise.libraryId, name: exercise.name, kg: top) }) {
      if top > 0 { GymRowNumber(number: WorkoutFormat.weight(top), unit: "kg") }
    } picture: { EmptyView() }
  }

  private func describe(_ changes: [WorkoutLogic.PlanChange]) -> String {
    changes.map { change in
      switch change {
      case .swapped(let from, let to): "You did \(to) where \(from) was."
      case .added(let name): "You added \(name)."
      case .removed(let name): "You left out \(name)."
      }
    }.joined(separator: " ")
  }

  private func keep(_ workout: WorkoutEntity) {
    let keeps = keepsChanges, name = routine?.title ?? "Workout"
    Task {
      await appState.finishWorkout(workoutId: workout.id, keepChanges: keeps)
      appState.showToast("Kept. \(name) is ticked on Today")
      if let close { close() } else { backToPage() }
    }
  }

  private func discard(_ workout: WorkoutEntity) {
    let unticks = model.startedUnticked, routineId = workout.routineId
    Task {
      await appState.undoable("Workout discarded", [.routine(routineId)]) {
        await appState.deleteWorkout(id: workout.id)
        if unticks, appState.routineSummaries().first(where: { $0.routine.id == routineId })?.today == .done { await appState.toggleRoutineDone(id: routineId) }
      }
      if let close { close() } else { backToPage() }
    }
  }
}

/// Typing a weight that would take too many taps.
private struct GymNumbersAlert: ViewModifier {
  @Binding var isPresented: Bool
  @Binding var draft: LoggedSet
  @State private var weight = ""
  @State private var reps = ""

  func body(content: Content) -> some View {
    content
      .onChange(of: isPresented) { _, shown in if shown { (weight, reps) = (draft.weight > 0 ? WorkoutFormat.weight(draft.weight) : "", "\(draft.reps)") } }
      .alert("This set", isPresented: $isPresented) {
        TextField("Weight in kg", text: $weight).keyboardType(.decimalPad)
        TextField("Reps", text: $reps).keyboardType(.numberPad)
        Button("Cancel", role: .cancel) {}
        Button("Use") {
          if let kg = Double(weight.replacingOccurrences(of: ",", with: ".")) { draft.weight = min(max(kg, 0), 999) } else if weight.isEmpty { draft.weight = 0 }
          if let count = Int(reps) { draft.reps = min(max(count, 1), 200) }
        }
      }
  }
}

// MARK: - All of a workout

/// Every exercise of the workout: go to one, swap it, look it up, add another.
private struct GymWorkoutList: View {
  @EnvironmentObject private var appState: AppState
  @Environment(\.dismiss) private var dismiss
  let workoutId: String
  @ObservedObject var model: PhoneGymModel
  let showDetail: (GymDetailTarget) -> Void
  let chosen: (String) -> Void

  private enum Picking: Identifiable {
    case add
    case swap(LoggedExercise)
    var id: String { if case .swap(let exercise) = self { return exercise.id } else { return "add" } }
  }
  @State private var picking: Picking?
  @State private var openID: String?

  var body: some View {
    let workout = appState.workouts.first { $0.id == workoutId }, list = workout?.log.exercises ?? [], now = model.exerciseId
    ScrollView {
      VStack(alignment: .leading, spacing: 0) {
        Text(workout?.sessionName ?? "Workout").look(SerenityLook.TextStyle(size: 22, weight: .medium, tracking: -0.02, scalesWith: .title3)).foregroundStyle(PhoneLook.ink).padding(.leading, 8).padding(.bottom, 8)
        ForEach(Array(list.enumerated()), id: \.element.id) { i, exercise in
          let isOpen = openID == exercise.id
          PhoneRow(
            time: "\(exercise.sets.count) of \(exercise.targetSets)", title: exercise.name,
            note: exercise.sets.isEmpty ? exercise.swappedFromName.map { "In place of \($0)" } : WorkoutFormat.sets(exercise.sets),
            isNow: exercise.id == now, isDone: exercise.isComplete, isOpen: isOpen, isFirst: i == 0, isLast: i == list.count - 1,
            toggle: { withAnimation(SerenityLook.Motion.row) { openID = isOpen ? nil : exercise.id } }
          ) { EmptyView() } actions: {
            Button(exercise.id == now ? "Go on" : "Do this now") {
              chosen(exercise.id)
              dismiss()
            }.buttonStyle(PhoneGoStyle())
            Button("How to") { showDetail(GymDetailTarget(libraryId: exercise.libraryId, name: exercise.name, kg: model.draft.weight)) }.buttonStyle(PhoneGoStyle(quiet: true))
            if exercise.sets.isEmpty {
              Button("Swap") { picking = .swap(exercise) }.buttonStyle(PhoneGoStyle(quiet: true))
              Button("Leave out") { Task { await appState.removeExercise(workoutId: workoutId, exerciseId: exercise.id) } }.buttonStyle(PhoneGoStyle(quiet: true))
            } else {
              Button("Undo last set") { Task { await appState.removeLastSet(workoutId: workoutId, exerciseId: exercise.id); chosen(exercise.id) } }.buttonStyle(PhoneGoStyle(quiet: true))
            }
          }
        }
        Button { picking = .add } label: {
          HStack(spacing: 8) {
            SerenityIconView(.plus).foregroundStyle(PhoneLook.sun).frame(width: 20, height: 20)
            Text("Add an exercise").look(PhoneText.row).foregroundStyle(PhoneLook.ink)
          }
          .frame(maxWidth: .infinity, minHeight: 52)
          .background(PhoneLook.ink.opacity(0.08), in: Capsule())
          .contentShape(Capsule())
        }
        .buttonStyle(.plain)
        .padding(.top, 14)
      }
      .padding(16)
      .padding(.top, 8)
    }
    .background(PhoneLook.background)
    .sheet(item: $picking) { mode in picker(mode).padding(.horizontal, 18).padding(.top, 14).presentationDragIndicator(.visible) }
  }

  @ViewBuilder
  private func picker(_ mode: Picking) -> some View {
    let plans = appState.routines.compactMap(\.plan)
    switch mode {
    case .add:
      ExercisePickerView(mode: .add(to: "today"), footnote: "Adds to today. The summary asks whether to keep it.", workouts: appState.workouts, plans: plans) { picked in
        picking = nil
        Task {
          for exercise in picked { await appState.addExercise(workoutId: workoutId, libraryId: exercise.libraryId, name: exercise.name) }
          let list = appState.workouts.first { $0.id == workoutId }?.log.exercises ?? []
          if let first = list.dropFirst(list.count - picked.count).first, list.count == picked.count || model.exerciseId == nil { chosen(first.id) }
        }
      } onCancel: { picking = nil }
    case .swap(let old):
      ExercisePickerView(mode: .swap(name: old.name, libraryId: old.libraryId), footnote: "The swap applies to today. The summary asks whether to keep it.", workouts: appState.workouts, plans: plans) { picked in
        picking = nil
        guard let picked = picked.first else { return }
        Task {
          await appState.swapExercise(workoutId: workoutId, exerciseId: old.id, libraryId: picked.libraryId, name: picked.name)
          if model.exerciseId == old.id { chosen(old.id) }
        }
      } onCancel: { picking = nil }
    }
  }
}
#endif
