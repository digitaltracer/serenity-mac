#if os(iOS)
import SwiftUI

/// The top of a Gym sheet: what it is, and the way out.
struct GymSheetTop: View {
  let title: String
  var note: String?
  var leave = "Done"
  let close: () -> Void

  var body: some View {
    HStack(alignment: .firstTextBaseline, spacing: 12) {
      VStack(alignment: .leading, spacing: 2) {
        Text(title).look(PhoneText.sheetTitle).foregroundStyle(PhoneLook.ink).accessibilityAddTraits(.isHeader)
        if let note { Text(note).look(PhoneText.note).foregroundStyle(PhoneLook.dim) }
      }
      .fixedSize(horizontal: false, vertical: true)
      Spacer(minLength: 0)
      Button(leave, action: close).buttonStyle(PhoneGoStyle(quiet: true)).padding(.trailing, -10)
    }
    .padding(.horizontal, 22)
    .padding(.top, 20)
  }
}

// MARK: - How to

/// One exercise, moving: what to do, what to avoid, and how it went lately. A finger turns the body.
struct GymHowTo: View {
  @EnvironmentObject private var appState: AppState
  @Environment(\.dismiss) private var dismiss
  let target: GymDetailTarget
  let day: String

  @State private var mistake: MovementMistake?

  var body: some View {
    let exercise = ExerciseLibrary.shared.exercise(id: target.libraryId), movement = MovementLibrary.shared.entry(libraryId: target.libraryId)
    let history = WorkoutLogic.history(of: WorkoutExerciseKey(libraryId: target.libraryId, name: target.name), before: day, in: appState.workouts)
    let kg = target.kg ?? history.first?.sets.map(\.weight).max()
    VStack(spacing: 0) {
      GymSheetTop(title: target.name, note: exercise.map(muscles) ?? "Your own exercise") { dismiss() }
      ScrollView {
        VStack(alignment: .leading, spacing: 0) {
          if let movement {
            MovementStand(clip: movement.id, kg: kg, mistake: mistake, perMetre: 158, turns: true)
              .frame(height: 340)
              .overlay(alignment: .bottomLeading) { if let mistake { avoid(mistake).padding(.horizontal, 22) } }
              .accessibilityElement()
              .accessibilityLabel("\(target.name), moving")
            if let plates = GymPlan.plates(target.libraryId, kg: kg) { Text(plates).look(PhoneText.note).foregroundStyle(PhoneLook.dim).frame(maxWidth: .infinity).padding(.top, 4) }
            mistakes(movement.mistakes)
          }
          VStack(alignment: .leading, spacing: 0) {
            if let steps = exercise?.steps, !steps.isEmpty {
              heading("How to")
              ForEach(Array(steps.enumerated()), id: \.offset) { i, step in
                HStack(alignment: .firstTextBaseline, spacing: 12) {
                  Text("\(i + 1)").look(PhoneText.time).foregroundStyle(PhoneLook.dim).frame(width: 16, alignment: .trailing)
                  Text(step).look(PhoneText.body).foregroundStyle(PhoneLook.ink).fixedSize(horizontal: false, vertical: true)
                }
                .padding(.vertical, 5)
                .accessibilityElement(children: .combine)
              }
            }
            if !history.isEmpty {
              heading("Lately")
              ForEach(Array(history.prefix(3).enumerated()), id: \.offset) { _, last in
                HStack(alignment: .firstTextBaseline) {
                  Text(WorkoutFormat.day(last.day, today: day).capitalizedFirst).look(PhoneText.body).foregroundStyle(PhoneLook.dim)
                  Spacer(minLength: 16)
                  Text(WorkoutFormat.sets(last.sets)).look(PhoneText.body).monospacedDigit().foregroundStyle(PhoneLook.ink).multilineTextAlignment(.trailing)
                }
                .frame(minHeight: 44)
                .overlay(alignment: .bottom) { PhoneLook.hairline.frame(height: 1) }
                .accessibilityElement(children: .combine)
              }
            }
            ForEach(exercise?.credits ?? [], id: \.self) { Text($0).look(PhoneText.tileName).foregroundStyle(PhoneLook.dim).padding(.top, 14) }
          }
          .padding(.horizontal, 22)
        }
        .padding(.bottom, 28)
      }
      .scrollIndicators(.hidden)
    }
    .background(PhoneLook.card.ignoresSafeArea())
  }

  private func muscles(_ exercise: LibraryExercise) -> String {
    let main = exercise.muscles.joined(separator: " and ")
    return exercise.secondary.isEmpty ? main : "\(main), with \(exercise.secondary.joined(separator: ", ").lowercased())"
  }

  private func heading(_ text: String) -> some View {
    Text(text).look(PhoneText.note).foregroundStyle(PhoneLook.dim).padding(.top, 26).padding(.bottom, 6).accessibilityAddTraits(.isHeader)
  }

  @ViewBuilder
  private func mistakes(_ all: [MovementMistake]) -> some View {
    let ghosts = all.filter(\.hasGhost), spoken = all.filter { !$0.hasGhost }
    VStack(alignment: .leading, spacing: 8) {
      if !ghosts.isEmpty {
        PhoneChoices(choices: [("Right form", MovementMistake?.none)] + ghosts.map { ($0.label, Optional($0)) }, selected: Optional(mistake)) { mistake = $0 }
      }
      if !spoken.isEmpty {
        Text((ghosts.isEmpty ? "Avoid: " : "Also avoid: ") + spoken.map { $0.label.prefix(1).lowercased() + $0.label.dropFirst() }.joined(separator: ", ") + ".").look(PhoneText.note).foregroundStyle(PhoneLook.dim).fixedSize(horizontal: false, vertical: true)
      }
    }
    .padding(.horizontal, 22)
    .padding(.top, 16)
  }

  private func avoid(_ mistake: MovementMistake) -> some View {
    Text("The faint one: \(mistake.label.prefix(1).lowercased() + mistake.label.dropFirst())").look(PhoneText.detail).foregroundStyle(PhoneLook.dim)
  }
}

// MARK: - Choosing an exercise

/// Exercises for today's workout: one in another's place, or several more.
struct GymPickSheet: View {
  @EnvironmentObject private var appState: AppState
  @Environment(\.dismiss) private var dismiss
  let title: String
  let note: String
  let day: String
  /// The one that gives way; nil while adding.
  var instead: PickedExercise?
  var there: Set<WorkoutExerciseKey> = []
  let done: ([PickedExercise]) -> Void

  @State private var shown: PickedExercise?
  @State private var chosen: [PickedExercise] = []
  @State private var types = false

  var body: some View {
    let current = shown ?? instead ?? PickedExercise(libraryId: "0122", name: "Barbell Squat")
    VStack(spacing: 0) {
      GymSheetTop(title: title, note: note, leave: "Cancel") { dismiss() }
      if !types {
        HStack(alignment: .top, spacing: 8) {
          VStack(alignment: .leading, spacing: 6) {
            Text(current.name).look(SerenityLook.TextStyle(size: 22, weight: .light, tracking: -0.03, scalesWith: .title3, growth: 1.25)).foregroundStyle(PhoneLook.ink).lineLimit(3)
            if let tip = GymPlan.tip(current.libraryId) { Text(tip).look(PhoneText.detail).foregroundStyle(PhoneLook.dim).lineLimit(3) }
          }
          .minimumScaleFactor(0.8)
          .frame(maxWidth: .infinity, alignment: .leading)
          .padding(.top, 14)
          MovementStand(clip: MovementLibrary.shared.entry(libraryId: current.libraryId)?.id, kg: GymPlan.lastWeight(WorkoutExerciseKey(libraryId: current.libraryId, name: current.name), before: day, in: appState.workouts))
            .frame(width: 200, height: 196)
        }
        .padding(.leading, 22)
        .transition(.opacity)
      }
      GymExerciseList(
        there: { key in there.contains(key) || chosen.contains { WorkoutExerciseKey(libraryId: $0.libraryId, name: $0.name) == key } },
        shown: $shown, types: $types, swaps: instead != nil, hidden: instead.map { WorkoutExerciseKey(libraryId: $0.libraryId, name: $0.name) },
        scope: instead.flatMap { GymPlan.group($0.libraryId) }.map { .group($0) } ?? .all, field: PhoneLook.ink.opacity(0.07), foot: chosen.isEmpty ? 0 : 72, picked: pick
      )
      .overlay(alignment: .bottom) {
        if !chosen.isEmpty {
          Button("Add \(chosen.count) to today") { done(chosen) }.buttonStyle(PhoneSaveStyle()).padding(.horizontal, 22).padding(.bottom, 8)
            .background(LinearGradient(colors: [PhoneLook.card.opacity(0), PhoneLook.card], startPoint: .top, endPoint: .center).padding(.top, -24).ignoresSafeArea())
            .transition(.opacity)
        }
      }
    }
    .animation(SerenityLook.Motion.row, value: chosen.isEmpty)
    .animation(SerenityLook.Motion.row, value: types)
    .background(PhoneLook.card.ignoresSafeArea())
  }

  private func pick(_ picked: PickedExercise) {
    PhoneHaptics.tick()
    guard instead == nil else { return done([picked]) }
    shown = picked
    let key = WorkoutExerciseKey(libraryId: picked.libraryId, name: picked.name)
    if let at = chosen.firstIndex(where: { WorkoutExerciseKey(libraryId: $0.libraryId, name: $0.name) == key }) { chosen.remove(at: at) } else if !there.contains(key) { chosen.append(picked) }
  }
}

// MARK: - A workout that is over

/// Writing down a workout from an earlier day, or putting one right.
struct GymCorrectSheet: View {
  @EnvironmentObject private var appState: AppState
  @Environment(\.dismiss) private var dismiss
  let was: WorkoutCorrection
  let day: String

  @State private var draft: WorkoutCorrection
  @State private var date: Date
  @State private var adds = false

  init(_ correction: WorkoutCorrection, day: String) {
    (was, self.day) = (correction, day)
    _draft = State(initialValue: correction)
    _date = State(initialValue: GoalReports.date(fromDayKey: correction.workout.day) ?? Date())
  }

  var body: some View {
    let workout = draft.workout, sessions = appState.routine(id: workout.routineId)?.plan?.sessions ?? []
    VStack(spacing: 0) {
      GymSheetTop(title: was.isNew ? "Add a past workout" : WorkoutFormat.day(workout.day, today: day).capitalizedFirst, note: was.isNew ? "Take out what you did not do" : nil, leave: "Cancel") { dismiss() }
      ScrollView {
        VStack(alignment: .leading, spacing: 0) {
          if was.isNew {
            HStack {
              Text("Day").look(PhoneText.body).foregroundStyle(PhoneLook.ink)
              Spacer()
              DatePicker("Day", selection: $date, in: ...Date(), displayedComponents: .date).labelsHidden().tint(PhoneLook.sun)
            }
            .frame(minHeight: 52)
            PhoneChoices(choices: sessions.map { ($0.name, Optional($0.id)) } + [("No session", nil)], selected: Optional(workout.sessionId)) { start($0) }
          } else {
            PhoneField(prompt: "Name of the session", text: Binding(get: { draft.workout.sessionName ?? "" }, set: { draft.workout.sessionName = $0.isEmpty ? nil : $0 })).frame(minHeight: 44)
          }
          ForEach(workout.log.exercises) { exercise in sets(exercise) }
          Button { adds = true } label: {
            HStack(spacing: 8) {
              SerenityIconView(.plus).foregroundStyle(PhoneLook.sun).frame(width: 20, height: 20)
              Text("Add an exercise").look(PhoneText.row).foregroundStyle(PhoneLook.ink)
            }
            .frame(maxWidth: .infinity, minHeight: 52)
            .background(PhoneLook.ink.opacity(0.08), in: Capsule())
            .contentShape(Capsule())
          }
          .buttonStyle(.plain)
          .padding(.top, 20)
          PhoneField(prompt: "A note", text: $draft.workout.note, lines: 1...5).padding(.top, 20)
          if was.isNew { Text("The day's tick stays as it is.").look(PhoneText.detail).foregroundStyle(PhoneLook.dim).padding(.top, 18) }
        }
        .padding(.horizontal, 22)
        .padding(.top, 8)
        .padding(.bottom, 24)
      }
      .scrollIndicators(.hidden)
      .scrollDismissesKeyboard(.interactively)
      .safeAreaInset(edge: .bottom) {
        Button("Save") {
          let kept = draft
          dismiss()
          if was.isNew || kept != was { Task { await appState.save(kept) } }
        }
        .buttonStyle(PhoneSaveStyle())
        .disabled(!draft.canSave)
        .padding(.horizontal, 22)
        .padding(.vertical, 8)
        .background(PhoneLook.card)
      }
    }
    .background(PhoneLook.card.ignoresSafeArea())
    .interactiveDismissDisabled(draft != was)
    .onChange(of: date) { _, _ in start(draft.workout.sessionId) }
    .sheet(isPresented: $adds) {
      GymPickSheet(title: "Add to \(workout.sessionName ?? "this workout")", note: WorkoutFormat.day(workout.day, today: day).capitalizedFirst, day: workout.day, there: Set(workout.log.exercises.map(\.key))) { picked in
        adds = false
        draft.add(picked, history: appState.workouts)
      }
      .environmentObject(appState)
    }
  }

  private func start(_ sessionId: String?) {
    let next = appState.correction(routineId: was.workout.routineId, day: RoutineDay.key(for: date), sessionId: sessionId)
    // A day that has a workout is not written over.
    guard next.isNew else { return appState.showToast("That day already has a workout") }
    draft = next
  }

  private func sets(_ exercise: LoggedExercise) -> some View {
    let hasWeight = GymPlan.takesWeight(exercise.libraryId)
    return VStack(alignment: .leading, spacing: 0) {
      HStack {
        Text(exercise.name).look(PhoneText.row).foregroundStyle(PhoneLook.ink).fixedSize(horizontal: false, vertical: true)
        Spacer(minLength: 8)
        remove("Take out \(exercise.name)") { draft.remove(exercise.id) }
      }
      ForEach(Array(exercise.sets.enumerated()), id: \.offset) { i, set in
        HStack(spacing: 8) {
          Text("Set \(i + 1)").look(PhoneText.note).foregroundStyle(PhoneLook.dim).frame(maxWidth: .infinity, alignment: .leading)
          if hasWeight || set.weight > 0 { GymTyped(value: set.weight, unit: "kg", keys: .decimalPad) { kg in draft.set(i, of: exercise.id) { $0.weight = kg } } }
          GymTyped(value: Double(set.reps), unit: set.reps == 1 ? "rep" : "reps", keys: .numberPad) { reps in draft.set(i, of: exercise.id) { $0.reps = Int(reps) } }
          remove("Take out set \(i + 1)") { draft.removeSet(i, of: exercise.id) }
        }
        .frame(minHeight: 48)
      }
      Button("Add a set") { draft.addSet(exercise.id) }.buttonStyle(PhoneGoStyle(quiet: true)).padding(.leading, -10)
    }
    .padding(.top, 14)
    .padding(.bottom, 6)
    .overlay(alignment: .bottom) { PhoneLook.hairline.frame(height: 1) }
  }

  private func remove(_ name: String, _ run: @escaping () -> Void) -> some View {
    Button { withAnimation(SerenityLook.Motion.row) { run() } } label: { SerenityIconView(.close, size: 18).foregroundStyle(PhoneLook.dim).frame(width: 40, height: 44).contentShape(Rectangle()) }
      .buttonStyle(.plain)
      .padding(.trailing, -10)
      .accessibilityLabel(name)
  }
}

/// A number that is typed in place.
private struct GymTyped: View {
  let value: Double
  let unit: String
  let keys: UIKeyboardType
  let set: (Double) -> Void
  @State private var text = ""
  @FocusState private var types: Bool

  var body: some View {
    HStack(alignment: .firstTextBaseline, spacing: 4) {
      TextField("", text: Binding(get: { types ? text : WorkoutFormat.weight(value) }, set: { typed in
        guard types else { return }
        text = typed
        if let number = Double(typed.replacingOccurrences(of: ",", with: ".")) { set(number) }
      }), prompt: Text(WorkoutFormat.weight(value)).foregroundStyle(PhoneLook.dim))
      .keyboardType(keys)
      .focused($types)
      .font(.system(size: 20, weight: .regular)).monospacedDigit()
      .multilineTextAlignment(.trailing)
      .foregroundStyle(PhoneLook.ink)
      .accessibilityLabel(unit)
      .accessibilityValue(WorkoutFormat.weight(value))
      Text(unit).look(PhoneText.tileUnit).foregroundStyle(PhoneLook.dim)
    }
    .padding(.horizontal, 12)
    .frame(width: 98, height: 40)
    .background(PhoneLook.ink.opacity(types ? 0.13 : 0.07), in: Capsule())
    .contentShape(Capsule())
    .onTapGesture { types = true }
    // Typing starts afresh; leaving it empty keeps the number.
    .onChange(of: types) { _, typing in if typing { text = "" } }
  }
}
#endif
