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
  @State private var pendingWorkoutId: String?

  func body(content: Content) -> some View {
    content
      .sheet(item: pickBinding, onDismiss: {
        if let id = pendingWorkoutId {
          pendingWorkoutId = nil
          request = .open(workoutId: id)
        }
      }) { item in
        if case .pick(let routineId) = item {
          PhoneSessionPicker(routineId: routineId) { workoutId in
            pendingWorkoutId = workoutId
            request = nil
          }
          .environmentObject(appState)
        }
      }
      .fullScreenCover(item: openBinding) { item in
        if case .open(let workoutId) = item {
          NavigationStack {
            PhoneWorkoutScreen(workoutId: workoutId) { request = nil }
              .toolbar(.hidden, for: .navigationBar)
          }
          .environmentObject(appState)
          .environment(\.serenityCompactLayout, true)
        }
      }
  }

  private var pickBinding: Binding<PhoneWorkoutRequest?> {
    Binding(
      get: { if case .pick = request { return request } else { return nil } },
      set: { if $0 == nil, case .pick = request { request = nil } }
    )
  }

  private var openBinding: Binding<PhoneWorkoutRequest?> {
    Binding(
      get: { if case .open = request { return request } else { return nil } },
      set: { if $0 == nil, case .open = request { request = nil } }
    )
  }
}

extension View {
  /// Hosts the session picker and the workout screen for Start buttons in this view.
  func phoneWorkoutLauncher(_ request: Binding<PhoneWorkoutRequest?>) -> some View {
    modifier(PhoneWorkoutLauncher(request: request))
  }
}

extension AppState {
  /// Start goes to the picker; a workout already under way today opens straight away.
  func phoneWorkoutRequest(routineId: String, now: Date = Date()) -> PhoneWorkoutRequest {
    if let workout = todayWorkout(routineId: routineId, now: now), workout.hasSets, !workout.isFinished {
      return .open(workoutId: workout.id)
    }
    return .pick(routineId: routineId)
  }
}

// MARK: - Which session?

struct PhoneSessionPicker: View {
  @EnvironmentObject private var appState: AppState
  @Environment(\.dismiss) private var dismiss
  let routineId: String
  let onStart: (String) -> Void

  @State private var path: [String] = []

  var body: some View {
    NavigationStack(path: $path) {
      ScrollView {
        VStack(alignment: .leading, spacing: 10) {
          HStack(alignment: .center) {
            VStack(alignment: .leading, spacing: 1) {
              Text("Which session?")
                .font(.system(size: 21, weight: .semibold))
              Text(context)
                .font(.system(size: 12.5))
                .foregroundStyle(SerenityPalette.textSecondary)
            }
            Spacer()
            Button("Cancel") { dismiss() }
              .buttonStyle(.plain)
              .font(.system(size: 15, weight: .medium))
              .foregroundStyle(SerenityPalette.accent)
              .frame(minHeight: 44)
          }
          if let today = appState.todayWorkout(routineId: routineId), today.hasSets {
            pickRow(title: "Carry on with \(today.sessionName ?? "today's workout")", subtitle: "\(today.loggedSetCount) sets logged today", raised: true) {
              onStart(today.id)
            }
          }
          ForEach(sessions) { session in
            pickRow(title: session.name, subtitle: appState.sessionSubtitle(session, routineId: routineId), raised: true) {
              start(session.id)
            }
          }
          pickRow(title: "No session today", subtitle: "Add exercises as you go", raised: false) {
            start(nil)
          }
          Button {
            Task {
              if let id = await appState.createSession(routineId: routineId, name: "New session") {
                path.append(id)
              }
            }
          } label: {
            Label("New session", systemImage: "plus")
              .font(.system(size: 15, weight: .medium))
              .foregroundStyle(SerenityPalette.accent)
              .frame(maxWidth: .infinity, minHeight: 46)
              .overlay(RoundedRectangle(cornerRadius: 14, style: .continuous).strokeBorder(SerenityPalette.border, style: StrokeStyle(lineWidth: 1.5, dash: [5, 4])))
              .contentShape(Rectangle())
          }
          .buttonStyle(.plain)
        }
        .padding(.horizontal, 18)
        .padding(.top, 14)
        .padding(.bottom, 20)
      }
      .background(SerenityPalette.panelBackground)
      .toolbar(.hidden, for: .navigationBar)
      .navigationDestination(for: String.self) { sessionId in
        PhoneSessionEditor(routineId: routineId, sessionId: sessionId)
      }
    }
    .presentationDetents([.medium, .large])
    .presentationDragIndicator(.visible)
  }

  private var sessions: [WorkoutSession] {
    appState.routine(id: routineId)?.plan?.sessions ?? []
  }

  /// "Gym · Thursday evening".
  private var context: String {
    let now = Date()
    let weekday = now.formatted(.dateTime.weekday(.wide))
    let hour = Calendar.current.component(.hour, from: now)
    let part = hour < 12 ? "morning" : hour < 17 ? "afternoon" : "evening"
    return "\(appState.routine(id: routineId)?.title ?? "Workout") · \(weekday) \(part)"
  }

  private func start(_ sessionId: String?) {
    Task {
      if let workout = await appState.startWorkout(routineId: routineId, sessionId: sessionId) {
        onStart(workout.id)
      }
    }
  }

  private func pickRow(title: String, subtitle: String, raised: Bool, action: @escaping () -> Void) -> some View {
    Button(action: action) {
      HStack(spacing: 12) {
        VStack(alignment: .leading, spacing: 1) {
          Text(title)
            .font(.system(size: raised ? 16 : 15, weight: raised ? .semibold : .medium))
            .foregroundStyle(SerenityPalette.textPrimary)
          Text(subtitle)
            .font(.system(size: 12.5))
            .foregroundStyle(SerenityPalette.textSecondary)
        }
        Spacer(minLength: 0)
        Image(systemName: "chevron.right")
          .font(.system(size: 14, weight: .semibold))
          .foregroundStyle(SerenityPalette.textSecondary)
      }
      .padding(.horizontal, 14)
      .frame(minHeight: 62)
      .background(raised ? SerenityPalette.panelBackgroundRaised : Color.clear, in: RoundedRectangle(cornerRadius: 14, style: .continuous))
      .overlay(RoundedRectangle(cornerRadius: 14, style: .continuous).stroke(SerenityPalette.border, lineWidth: 1))
      .contentShape(Rectangle())
    }
    .buttonStyle(.plain)
  }
}

// MARK: - Logging

private enum PhonePickerMode: Identifiable {
  case add
  case swap(exerciseId: String, libraryId: String?, name: String)

  var id: String {
    switch self {
    case .add: return "add"
    case .swap(let id, _, _): return "swap-\(id)"
    }
  }
}

private struct PhoneDetailTarget: Identifiable {
  let libraryId: String?
  let name: String
  var kg: Double?
  var id: String { "\(libraryId ?? "")-\(name)" }
}

struct PhoneWorkoutScreen: View {
  @EnvironmentObject private var appState: AppState
  let workoutId: String
  let onClose: () -> Void

  @State private var currentId: String?
  @State private var drafts: [String: LoggedSet] = [:]
  @State private var pickerMode: PhonePickerMode?
  @State private var detail: PhoneDetailTarget?
  @State private var showFinish = false
  @State private var hideSameAsLast = false
  @FocusState private var numberFocused: Bool

  var body: some View {
    TimelineView(.periodic(from: .now, by: 30)) { context in
      if let workout {
        ScrollView {
          VStack(alignment: .leading, spacing: 10) {
            topBar(workout)
            header(workout, now: context.date)
            if !hideSameAsLast, !workout.hasSets, let last = appState.lastOfSession(for: workout) {
              sameAsLastBanner(workout, last: last)
            }
            ForEach(workout.log.exercises) { exercise in
              if exercise.id == activeId(workout) {
                currentCard(exercise, workout: workout)
              } else {
                compactCard(exercise, workout: workout)
              }
            }
            dashedButton("Add exercise") { pickerMode = .add }
          }
          .padding(.horizontal, 14)
          .padding(.vertical, 8)
        }
        .scrollDismissesKeyboard(.interactively)
        .background(SerenityPalette.windowBackground.ignoresSafeArea())
      } else {
        Color.clear.onAppear(perform: onClose)
      }
    }
    .toolbar {
      ToolbarItemGroup(placement: .keyboard) {
        Spacer()
        Button("Done") { numberFocused = false }
      }
    }
    .sheet(item: $pickerMode) { mode in
      picker(mode)
        .padding(.horizontal, 18)
        .padding(.top, 14)
        .presentationDetents([.large])
        .presentationDragIndicator(.visible)
    }
    .sheet(item: $detail) { target in
      ExerciseDetailView(libraryId: target.libraryId, name: target.name, workouts: appState.workouts, today: workout?.day ?? "", kg: target.kg) { detail = nil }
        .presentationDetents([.large])
        .presentationDragIndicator(.visible)
    }
    .sheet(isPresented: $showFinish) {
      if let workout {
        PhoneFinishSheet(workout: workout) {
          showFinish = false
          onClose()
        }
        .environmentObject(appState)
        .presentationDetents([.medium, .large])
        .presentationDragIndicator(.visible)
      }
    }
  }

  private var workout: WorkoutEntity? {
    appState.workouts.first { $0.id == workoutId }
  }

  private func activeId(_ workout: WorkoutEntity) -> String? {
    if let currentId, workout.log.exercises.contains(where: { $0.id == currentId }) { return currentId }
    return workout.log.exercises.first { !$0.isComplete }?.id
  }

  private func weightStep(_ exercise: LoggedExercise, workout: WorkoutEntity) -> Double {
    appState.routine(id: workout.routineId)?.plan?.sessions
      .flatMap(\.exercises).first { $0.id == exercise.plannedId }?.weightStep ?? PlannedExercise.defaultWeightStep
  }

  // MARK: Header

  private func topBar(_ workout: WorkoutEntity) -> some View {
    HStack {
      Button(action: onClose) {
        Label("Hide", systemImage: "chevron.down")
          .font(.system(size: 15, weight: .medium))
          .foregroundStyle(SerenityPalette.accent)
          .frame(minHeight: 44)
      }
      .buttonStyle(.plain)
      Spacer()
      Button("Finish") {
        numberFocused = false
        if workout.hasSets || PhoneHealthLink.shared.numbers(for: workout) != nil {
          showFinish = true
        } else {
          // Nothing logged: leave no empty record behind.
          Task {
            await appState.deleteWorkout(id: workout.id)
            onClose()
          }
        }
      }
      .buttonStyle(SerenitySecondaryButtonStyle())
    }
  }

  private func header(_ workout: WorkoutEntity, now: Date) -> some View {
    let minutes = workout.startedAt.map { max(Int(now.timeIntervalSince($0) / 60), 0) } ?? 0
    let planned = max(workout.plannedSetCount, 1)
    let routineTitle = appState.routine(id: workout.routineId)?.title ?? "Workout"
    return VStack(alignment: .leading, spacing: 8) {
      VStack(alignment: .leading, spacing: 1) {
        Text(workout.sessionName ?? "Workout")
          .font(.system(size: 27, weight: .bold))
        Text("\(routineTitle) · \(minutes) min · \(workout.loggedSetCount) of \(workout.plannedSetCount) sets")
          .font(.system(size: 12.5))
          .foregroundStyle(SerenityPalette.textSecondary)
          .monospacedDigit()
      }
      GeometryReader { proxy in
        ZStack(alignment: .leading) {
          Capsule().fill(SerenityPalette.thinBorder)
          Capsule().fill(SerenityPalette.routineAccent)
            .frame(width: proxy.size.width * min(CGFloat(workout.loggedSetCount) / CGFloat(planned), 1))
        }
      }
      .frame(height: 7)
      .accessibilityLabel("\(workout.loggedSetCount) of \(workout.plannedSetCount) sets")
    }
  }

  private func sameAsLastBanner(_ workout: WorkoutEntity, last: WorkoutEntity) -> some View {
    VStack(alignment: .leading, spacing: 10) {
      VStack(alignment: .leading, spacing: 1) {
        Text("Same as last \(workout.sessionName ?? "time")?")
          .font(.system(size: 15, weight: .medium))
        Text("\(WorkoutFormat.day(last.day, today: workout.day).capitalizedFirst) · \(last.loggedSetCount) sets")
          .font(.system(size: 12.5))
          .foregroundStyle(SerenityPalette.textSecondary)
      }
      HStack(spacing: 8) {
        Button {
          PhoneHaptics.tick()
          Task { await appState.logAllSameAsLast(workoutId: workout.id) }
        } label: {
          Text("Log it all the same").frame(maxWidth: .infinity)
        }
        .buttonStyle(SerenityPrimaryButtonStyle())
        Button("Set by set") { hideSameAsLast = true }
          .buttonStyle(SerenitySecondaryButtonStyle())
      }
    }
    .padding(14)
    .workoutCard()
  }

  // MARK: Cards

  private func compactCard(_ exercise: LoggedExercise, workout: WorkoutEntity) -> some View {
    let last = WorkoutLogic.lastTime(of: exercise.key, before: workout.day, in: appState.workouts)
    let subtitle: String
    if exercise.sets.isEmpty {
      let lastWeight = last?.sets.map(\.weight).max()
      subtitle = WorkoutFormat.target(exercise.targetSets, exercise.targetReps) + (lastWeight.map { $0 > 0 ? " · last \(WorkoutFormat.weight($0)) kg" : "" } ?? "")
    } else {
      let progress = WorkoutFormat.progress(WorkoutLogic.progress(of: exercise, day: workout.day, history: appState.workouts))
      subtitle = WorkoutFormat.sets(exercise.sets) + (progress.map { " · \($0)" } ?? "")
    }
    return HStack(spacing: 10) {
      ExerciseDrawingView(libraryId: exercise.libraryId)
      VStack(alignment: .leading, spacing: 1) {
        Text(exercise.name)
          .font(.system(size: 15, weight: .medium))
        Text(subtitle)
          .font(.system(size: 12.5))
          .foregroundStyle(SerenityPalette.textSecondary)
          .monospacedDigit()
      }
      Spacer(minLength: 0)
      if exercise.isComplete {
        Image(systemName: "checkmark")
          .font(.system(size: 17, weight: .bold))
          .foregroundStyle(SerenityPalette.routineAccent)
      }
    }
    .padding(.horizontal, 12)
    .padding(.vertical, 10)
    .workoutCard()
    .contentShape(Rectangle())
    .onTapGesture { withAnimation(.easeOut(duration: 0.2)) { currentId = exercise.id } }
    .accessibilityAddTraits(.isButton)
    .accessibilityHint("Log this exercise")
  }

  private func currentCard(_ exercise: LoggedExercise, workout: WorkoutEntity) -> some View {
    let last = WorkoutLogic.lastTime(of: exercise.key, before: workout.day, in: appState.workouts)
    let draft = drafts[exercise.id] ?? WorkoutLogic.draft(for: exercise, day: workout.day, history: appState.workouts)
    let step = weightStep(exercise, workout: workout)
    let nextIndex = exercise.sets.count
    let movement = MovementLibrary.shared.entry(libraryId: exercise.libraryId)
    let howTo = PhoneDetailTarget(libraryId: exercise.libraryId, name: exercise.name, kg: draft.weight > 0 ? draft.weight : nil)
    return VStack(alignment: .leading, spacing: 9) {
      if let movement {
        PhoneMovementStrip(clip: movement.id, kg: draft.weight)
          .padding(EdgeInsets(top: -12, leading: -12, bottom: 3, trailing: -12))
      }
      HStack(alignment: .center, spacing: 12) {
        if movement == nil {
          ExerciseDrawingView(libraryId: exercise.libraryId, size: 74, animated: true)
            .onTapGesture { detail = howTo }
        }
        VStack(alignment: .leading, spacing: 2) {
          Text(exercise.name)
            .font(.system(size: 17, weight: .semibold))
          Text(last.map { "Last time \(WorkoutFormat.sets($0.sets))" } ?? "First time")
            .font(.system(size: 12.5))
            .foregroundStyle(SerenityPalette.textSecondary)
            .monospacedDigit()
          HStack(spacing: 14) {
            Button(movement?.mistakes.isEmpty == false ? "Check my form" : "How to do it") { detail = howTo }
            Button {
              pickerMode = .swap(exerciseId: exercise.id, libraryId: exercise.libraryId, name: exercise.name)
            } label: {
              Label("Swap", systemImage: "arrow.left.arrow.right")
            }
          }
          .buttonStyle(.plain)
          .font(.system(size: 13, weight: .medium))
          .foregroundStyle(SerenityPalette.accent)
          .padding(.top, 3)
        }
        Spacer(minLength: 0)
        Menu {
          if !exercise.sets.isEmpty {
            Button("Undo last set", systemImage: "arrow.uturn.backward") {
              Task { await appState.removeLastSet(workoutId: workout.id, exerciseId: exercise.id) }
            }
          }
          Button("Remove from today", systemImage: "trash", role: .destructive) {
            Task { await appState.removeExercise(workoutId: workout.id, exerciseId: exercise.id) }
          }
        } label: {
          Image(systemName: "ellipsis")
            .font(.system(size: 15, weight: .semibold))
            .foregroundStyle(SerenityPalette.textSecondary)
            .frame(width: 36, height: 44)
        }
        .accessibilityLabel("More for \(exercise.name)")
      }
      ForEach(Array(exercise.sets.enumerated()), id: \.offset) { index, set in
        HStack(spacing: 10) {
          Text("\(index + 1)")
            .font(.system(size: 12.5, weight: .semibold))
            .foregroundStyle(SerenityPalette.textSecondary)
            .frame(width: 18, alignment: .leading)
          Text(WorkoutFormat.set(set))
            .font(.system(size: 14))
            .monospacedDigit()
          Spacer()
          Image(systemName: "checkmark")
            .font(.system(size: 14, weight: .bold))
            .foregroundStyle(SerenityPalette.routineAccent)
        }
        .frame(minHeight: 34)
      }
      HStack(spacing: 10) {
        Text("\(nextIndex + 1)")
          .font(.system(size: 12.5, weight: .semibold))
          .foregroundStyle(SerenityPalette.accent)
          .frame(width: 18, alignment: .leading)
        Group {
          if let previous = last?.sets, nextIndex < previous.count {
            Text("last time \(WorkoutFormat.set(previous[nextIndex]))")
          } else if nextIndex >= exercise.targetSets {
            Text("an extra set")
          } else {
            Text("set \(nextIndex + 1) of \(exercise.targetSets)")
          }
        }
        .font(.system(size: 12.5))
        .foregroundStyle(SerenityPalette.textSecondary)
        Spacer()
      }
      .frame(minHeight: 34)
      HStack(spacing: 8) {
        PhoneNumberStepper(
          value: Binding(get: { draft.weight }, set: { drafts[exercise.id] = LoggedSet(weight: max($0, 0), reps: draft.reps) }),
          step: step,
          unit: "kg",
          decimals: true,
          focused: $numberFocused
        )
        PhoneNumberStepper(
          value: Binding(get: { Double(draft.reps) }, set: { drafts[exercise.id] = LoggedSet(weight: draft.weight, reps: max(Int($0), 0)) }),
          step: 1,
          unit: "reps",
          decimals: false,
          focused: $numberFocused
        )
      }
      if let movement, let mount = MovementLibrary.shared.mount(clip: movement.id), let load = MovementPlates.caption(mount, kg: draft.weight) {
        Text(load)
          .font(.system(size: 12.5))
          .foregroundStyle(SerenityPalette.textSecondary)
          .monospacedDigit()
          .frame(maxWidth: .infinity)
      }
      Button {
        numberFocused = false
        PhoneHaptics.tick()
        let set = draft
        drafts[exercise.id] = nil
        Task {
          await appState.logSet(workoutId: workout.id, exerciseId: exercise.id, set: set)
          advance(after: exercise.id)
        }
      } label: {
        Text("Done · set \(nextIndex + 1)")
          .font(.system(size: 16, weight: .semibold))
          .frame(maxWidth: .infinity, minHeight: 38)
      }
      .buttonStyle(SerenityPrimaryButtonStyle())
    }
    .padding(12)
    .workoutCard(highlighted: true)
  }

  /// After the last planned set, move on to the next exercise not yet done.
  private func advance(after exerciseId: String) {
    guard let workout, let exercise = workout.log.exercises.first(where: { $0.id == exerciseId }), exercise.isComplete else { return }
    let list = workout.log.exercises
    let start = (list.firstIndex { $0.id == exerciseId } ?? 0) + 1
    let next = (list[start...] + list[..<min(start, list.count)]).first { !$0.isComplete }
    withAnimation(.easeOut(duration: 0.2)) { currentId = next?.id }
  }

  private func dashedButton(_ title: String, action: @escaping () -> Void) -> some View {
    Button(action: action) {
      Label(title, systemImage: "plus")
        .font(.system(size: 15, weight: .medium))
        .foregroundStyle(SerenityPalette.accent)
        .frame(maxWidth: .infinity, minHeight: 46)
        .overlay(RoundedRectangle(cornerRadius: 14, style: .continuous).strokeBorder(SerenityPalette.border, style: StrokeStyle(lineWidth: 1.5, dash: [5, 4])))
        .contentShape(Rectangle())
    }
    .buttonStyle(.plain)
  }

  @ViewBuilder private func picker(_ mode: PhonePickerMode) -> some View {
    let plans = appState.routines.compactMap(\.plan)
    switch mode {
    case .add:
      ExercisePickerView(mode: .add(to: "today"), footnote: "Adds to today. Finishing asks whether to keep it.", workouts: appState.workouts, plans: plans) { picked in
        pickerMode = nil
        Task {
          for exercise in picked { await appState.addExercise(workoutId: workoutId, libraryId: exercise.libraryId, name: exercise.name) }
          if let added = workout?.log.exercises.last { currentId = added.id }
        }
      } onCancel: { pickerMode = nil }
    case .swap(let exerciseId, let libraryId, let name):
      ExercisePickerView(mode: .swap(name: name, libraryId: libraryId), footnote: "The swap applies to today. Finishing asks whether to keep it.", workouts: appState.workouts, plans: plans) { picked in
        pickerMode = nil
        guard let picked = picked.first else { return }
        drafts[exerciseId] = nil
        Task { await appState.swapExercise(workoutId: workoutId, exerciseId: exerciseId, libraryId: picked.libraryId, name: picked.name) }
      } onCancel: { pickerMode = nil }
    }
  }
}

/// The lift across the top of the set card, with the plates for the weight below it.
private struct PhoneMovementStrip: View {
  let clip: String
  let kg: Double
  @State private var shown: Double?

  var body: some View {
    MovementView(clip: clip, kg: shown ?? kg)
      .frame(height: 226)
      .clipShape(UnevenRoundedRectangle(topLeadingRadius: 15, topTrailingRadius: 15, style: .continuous))
      .task(id: kg) {
        // Typing "82.5" passes through 8 and 82; wait for the number to settle.
        if shown != nil { try? await Task.sleep(for: .milliseconds(180)) }
        if !Task.isCancelled { shown = kg }
      }
  }
}

/// Minus, the number (tap to type), plus.
struct PhoneNumberStepper: View {
  @Binding var value: Double
  let step: Double
  let unit: String
  let decimals: Bool
  var focused: FocusState<Bool>.Binding

  var body: some View {
    HStack(spacing: 0) {
      stepButton("minus", label: unit == "kg" ? "Less weight" : "Fewer reps") { value = max(0, value - step) }
      HStack(spacing: 3) {
        TextField("0", value: $value, format: .number.precision(.fractionLength(0...2)))
          .keyboardType(decimals ? .decimalPad : .numberPad)
          .multilineTextAlignment(.trailing)
          .fixedSize()
          .focused(focused)
        Text(unit)
      }
      .font(.system(size: 17, weight: .semibold))
      .monospacedDigit()
      .frame(maxWidth: .infinity)
      stepButton("plus", label: unit == "kg" ? "More weight" : "More reps") { value += step }
    }
    .frame(height: 50)
    .background(SerenityPalette.panelBackgroundRaised, in: RoundedRectangle(cornerRadius: 13, style: .continuous))
    .overlay(RoundedRectangle(cornerRadius: 13, style: .continuous).stroke(SerenityPalette.border, lineWidth: 1))
  }

  private func stepButton(_ symbol: String, label: String, action: @escaping () -> Void) -> some View {
    Button {
      PhoneHaptics.tick()
      action()
    } label: {
      Image(systemName: symbol)
        .font(.system(size: 17, weight: .medium))
        .foregroundStyle(SerenityPalette.textSecondary)
        .frame(width: 44, height: 50)
        .contentShape(Rectangle())
    }
    .buttonStyle(.plain)
    .accessibilityLabel(label)
  }
}

// MARK: - Finish

struct PhoneFinishSheet: View {
  @EnvironmentObject private var appState: AppState
  let workout: WorkoutEntity
  let onDone: () -> Void

  @State private var keepChanges = false

  var body: some View {
    let session = appState.routine(id: workout.routineId)?.plan?.session(id: workout.sessionId)
    let changes = session.map { WorkoutLogic.changes(in: workout, against: $0) } ?? []
    ScrollView {
      VStack(alignment: .leading, spacing: 13) {
        HStack(spacing: 12) {
          SerenityCheckbox(isOn: true, size: 38, style: .routine)
          VStack(alignment: .leading, spacing: 1) {
            Text("\(workout.sessionName ?? "Workout") done")
              .font(.system(size: 21, weight: .semibold))
            Text(summaryLine)
              .font(.system(size: 12.5))
              .foregroundStyle(SerenityPalette.textSecondary)
              .monospacedDigit()
          }
        }
        progressCard
        if let watch = PhoneHealthLink.shared.numbers(for: workout) {
          PhoneWatchNumbersCard(numbers: watch)
        }
        if let session, !changes.isEmpty {
          VStack(alignment: .leading, spacing: 10) {
            VStack(alignment: .leading, spacing: 1) {
              Text("Keep today's change in \(session.name)?")
                .font(.system(size: 15, weight: .medium))
              Text(describe(changes))
                .font(.system(size: 12.5))
                .foregroundStyle(SerenityPalette.textSecondary)
                .fixedSize(horizontal: false, vertical: true)
            }
            HStack(spacing: 8) {
              Button { keepChanges = false } label: { Text("Just today").frame(maxWidth: .infinity) }
                .buttonStyle(SerenityPillButtonStyle(selected: !keepChanges))
              Button { keepChanges = true } label: { Text("Update \(session.name)").lineLimit(1).frame(maxWidth: .infinity) }
                .buttonStyle(SerenityPillButtonStyle(selected: keepChanges))
            }
          }
          .padding(12)
          .workoutCard(inner: true)
        }
        Button {
          Task {
            await appState.finishWorkout(workoutId: workout.id, keepChanges: keepChanges)
            onDone()
          }
        } label: {
          Text("Done")
            .font(.system(size: 16, weight: .semibold))
            .frame(maxWidth: .infinity, minHeight: 38)
        }
        .buttonStyle(SerenityPrimaryButtonStyle())
      }
      .padding(18)
    }
    .task { await PhoneHealthLink.shared.refresh(appState: appState) }
  }

  private var summaryLine: String {
    let exercises = workout.log.exercises.filter { !$0.sets.isEmpty }.count
    var parts = ["\(workout.loggedSetCount) sets", exercises == 1 ? "1 exercise" : "\(exercises) exercises"]
    if let summary = appState.routineSummaries().first(where: { $0.routine.id == workout.routineId }), summary.today == .done {
      if let progress = summary.weekProgress {
        parts.append("\(summary.routine.title) ticked, \(progress.done) of \(progress.target)")
      } else {
        parts.append("\(summary.routine.title) ticked")
      }
    }
    return parts.joined(separator: " · ")
  }

  @ViewBuilder private var progressCard: some View {
    let logged = workout.log.exercises.filter { !$0.sets.isEmpty }
    let rows = logged.map { ($0, WorkoutLogic.progress(of: $0, day: workout.day, history: appState.workouts)) }
    let moved = rows.filter { WorkoutFormat.progress($0.1) != nil }
    let others = rows.filter { WorkoutFormat.progress($0.1) == nil }
    if !rows.isEmpty {
      VStack(spacing: 0) {
        ForEach(Array(moved.enumerated()), id: \.offset) { index, row in
          if index > 0 { Divider().overlay(SerenityPalette.thinBorder) }
          field(row.0.name) {
            Text(WorkoutFormat.sets(row.0.sets)) + Text(" · \(WorkoutFormat.progress(row.1) ?? "")").foregroundColor(SerenityPalette.routineAccent)
          }
        }
        if !others.isEmpty {
          if !moved.isEmpty { Divider().overlay(SerenityPalette.thinBorder) }
          if others.count == 1, let only = others.first {
            field(only.0.name) { Text(WorkoutFormat.sets(only.0.sets)) }
          } else {
            field(othersLabel(others.count, hasMoved: !moved.isEmpty)) { Text(othersValue) }
          }
        }
      }
      .padding(.horizontal, 12)
      .workoutCard(inner: true)
    }
  }

  private func othersLabel(_ count: Int, hasMoved: Bool) -> String {
    let words = ["", "One", "Two", "Three", "Four", "Five", "Six"]
    let number = count < words.count ? words[count] : "\(count)"
    return hasMoved ? "\(number) others" : "\(number) exercises"
  }

  private var othersValue: String {
    guard let last = appState.lastOfSession(for: workout) else { return "logged" }
    return "same as \(WorkoutFormat.day(last.day, today: workout.day))"
  }

  private func field<Value: View>(_ label: String, @ViewBuilder value: () -> Value) -> some View {
    HStack {
      Text(label)
        .foregroundStyle(SerenityPalette.textSecondary)
      Spacer(minLength: 8)
      value()
        .fontWeight(.semibold)
        .monospacedDigit()
        .multilineTextAlignment(.trailing)
    }
    .font(.system(size: 13.5))
    .frame(minHeight: 40)
  }

  private func describe(_ changes: [WorkoutLogic.PlanChange]) -> String {
    changes.map { change in
      switch change {
      case .swapped(let from, let to): return "You did \(to) where \(from) was."
      case .added(let name): return "You added \(name)."
      case .removed(let name): return "You left out \(name)."
      }
    }.joined(separator: " ")
  }
}

/// "From your Apple Watch": time, heart rate and active calories, then the heart rate through it.
struct PhoneWatchNumbersCard: View {
  let numbers: WatchWorkoutNumbers

  var body: some View {
    VStack(alignment: .leading, spacing: 8) {
      Label("FROM YOUR APPLE WATCH", systemImage: "applewatch")
        .font(.system(size: 11, weight: .semibold))
        .tracking(0.9)
        .foregroundStyle(SerenityPalette.textSecondary)
      HStack(alignment: .top, spacing: 6) {
        stat("\(numbers.minutes) min", "\(numbers.start.formatted(date: .omitted, time: .shortened)) to \(numbers.end.formatted(date: .omitted, time: .shortened))")
        if let average = numbers.averageHeartRate {
          stat("\(Int(average.rounded())) bpm", numbers.peakHeartRate.map { "average, peak \(Int($0.rounded()))" } ?? "average")
        }
        if let calories = numbers.activeCalories {
          stat("\(Int(calories.rounded())) kcal", "active")
        }
      }
      WatchHeartView(numbers: numbers)
    }
    .padding(12)
    .workoutCard(inner: true)
  }

  private func stat(_ value: String, _ caption: String) -> some View {
    VStack(alignment: .leading, spacing: 1) {
      Text(value)
        .font(.system(size: 19, weight: .semibold))
        .monospacedDigit()
      Text(caption)
        .font(.system(size: 12.5))
        .foregroundStyle(SerenityPalette.textSecondary)
    }
    .frame(maxWidth: .infinity, alignment: .leading)
  }
}

extension View {
  func workoutCard(highlighted: Bool = false, inner: Bool = false) -> some View {
    background(inner ? SerenityPalette.windowBackground : SerenityPalette.panelBackground, in: RoundedRectangle(cornerRadius: 16, style: .continuous))
      .overlay(RoundedRectangle(cornerRadius: 16, style: .continuous).stroke(highlighted ? SerenityPalette.accent : SerenityPalette.border, lineWidth: highlighted ? 1.5 : 1))
  }
}
#endif
