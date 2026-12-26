#if os(iOS)
import SwiftUI

/// A workout routine's own page: its week, its sessions in order, history and the Watch link.
struct PhoneGymView: View {
  @EnvironmentObject private var appState: AppState
  let routineId: String

  @State private var request: PhoneWorkoutRequest?
  @State private var renaming: WorkoutSession?
  @State private var renameText = ""
  @State private var deleting: WorkoutSession?
  @State private var editingRoutine = false
  @State private var openSession: String?
  @State private var confirmDeleteRoutine = false
  @Environment(\.dismiss) private var dismiss

  var body: some View {
    let routine = appState.routine(id: routineId)
    let summary = appState.routineSummaries().first { $0.routine.id == routineId }
    List {
      Section {
        VStack(alignment: .leading, spacing: 2) {
          Text(routine?.title ?? "Workout")
            .font(.system(size: 31, weight: .bold))
          Text(subtitle(routine))
            .font(.system(size: 12.5))
            .foregroundStyle(SerenityPalette.textSecondary)
        }
        .listRowBackground(Color.clear)
        .listRowInsets(EdgeInsets(top: 0, leading: 2, bottom: 0, trailing: 2))
      }
      Section {
        if let summary {
          HStack(spacing: 12) {
            PhoneRoutineDots(marks: summary.lastSevenDays)
            Text(weekLine(summary))
              .font(.system(size: 15))
            Spacer()
            Text(summary.streakLabel)
              .font(.system(size: 15, weight: .medium))
              .monospacedDigit()
          }
          .frame(minHeight: 44)
          .gymRow()
        }
      }

      Section {
        ForEach(routine?.plan?.sessions ?? []) { session in
          Button {
            openSession = session.id
          } label: {
            HStack {
              VStack(alignment: .leading, spacing: 1) {
                Text(session.name)
                  .font(.system(size: 15, weight: .medium))
                  .foregroundStyle(SerenityPalette.textPrimary)
                Text(appState.sessionSubtitle(session, routineId: routineId))
                  .font(.system(size: 12.5))
                  .foregroundStyle(SerenityPalette.textSecondary)
              }
              Spacer()
              Image(systemName: "chevron.right")
                .font(.system(size: 13, weight: .semibold))
                .foregroundStyle(SerenityPalette.textSecondary)
            }
            .frame(minHeight: 44)
            .contentShape(Rectangle())
          }
          .buttonStyle(.plain)
          .gymRow()
          .swipeActions(edge: .trailing) {
            Button(role: .destructive) { deleting = session } label: { Label("Delete", systemImage: "trash") }
            Button {
              renameText = session.name
              renaming = session
            } label: { Label("Rename", systemImage: "pencil") }
              .tint(SerenityPalette.accent)
          }
        }
        .onMove { source, destination in
          Task { await appState.moveSessions(routineId: routineId, from: source, to: destination) }
        }
        Button {
          Task {
            if let id = await appState.createSession(routineId: routineId, name: "New session") { openSession = id }
          }
        } label: {
          Label("New session", systemImage: "plus")
            .font(.system(size: 15, weight: .medium))
            .foregroundStyle(SerenityPalette.accent)
            .frame(minHeight: 44)
        }
        .buttonStyle(.plain)
        .gymRow()
      } header: {
        Text("SESSIONS")
          .font(.system(size: 11, weight: .semibold))
          .tracking(0.9)
      } footer: {
        if (routine?.plan?.sessions.count ?? 0) > 1 {
          Text("Hold and drag to reorder. Swipe to rename or delete.")
        }
      }

      Section {
        NavigationLink {
          PhoneWorkoutHistoryView(routineId: routineId)
        } label: {
          HStack {
            Text("History and progress")
              .font(.system(size: 15, weight: .medium))
            Spacer()
            Text(appState.workouts(routineId: routineId).count == 1 ? "1 workout" : "\(appState.workouts(routineId: routineId).count) workouts")
              .font(.system(size: 12.5))
              .foregroundStyle(SerenityPalette.textSecondary)
          }
          .frame(minHeight: 40)
        }
        .gymRow()
        PhoneGymWatchRow(routineId: routineId)
          .gymRow()
      }

      Section {
        Button {
          request = appState.phoneWorkoutRequest(routineId: routineId)
        } label: {
          Text(startTitle)
            .font(.system(size: 16, weight: .semibold))
            .frame(maxWidth: .infinity, minHeight: 38)
        }
        .buttonStyle(SerenityPrimaryButtonStyle())
        .listRowBackground(Color.clear)
        .listRowInsets(EdgeInsets())
      }
    }
    .listStyle(.insetGrouped)
    .scrollContentBackground(.hidden)
    .background(SerenityPalette.windowBackground)
    .phonePushedPage()
    .navigationBarTitleDisplayMode(.inline)
    .toolbar {
      ToolbarItem(placement: .primaryAction) {
        Menu {
          Button("Edit routine", systemImage: "pencil") { editingRoutine = true }
          Button("Delete routine", systemImage: "trash", role: .destructive) { confirmDeleteRoutine = true }
        } label: {
          Image(systemName: "ellipsis")
        }
        .accessibilityLabel("More for \(routine?.title ?? "workout")")
      }
    }
    .navigationDestination(item: $openSession) { sessionId in
      PhoneSessionEditor(routineId: routineId, sessionId: sessionId)
    }
    .phoneWorkoutLauncher($request)
    .alert("Rename session", isPresented: Binding(get: { renaming != nil }, set: { if !$0 { renaming = nil } })) {
      TextField("Name", text: $renameText)
      Button("Cancel", role: .cancel) { renaming = nil }
      Button("Save") {
        if let session = renaming {
          Task { await appState.renameSession(routineId: routineId, sessionId: session.id, name: renameText) }
        }
        renaming = nil
      }
    }
    .confirmationDialog(
      "Delete \(deleting?.name ?? "session")?",
      isPresented: Binding(get: { deleting != nil }, set: { if !$0 { deleting = nil } }),
      titleVisibility: .visible
    ) {
      Button("Delete session", role: .destructive) {
        if let session = deleting {
          Task { await appState.deleteSession(routineId: routineId, sessionId: session.id) }
        }
        deleting = nil
      }
    } message: {
      Text("Past workouts stay in History.")
    }
    .confirmationDialog("Delete \(routine?.title ?? "routine")?", isPresented: $confirmDeleteRoutine, titleVisibility: .visible) {
      Button("Delete routine", role: .destructive) {
        Task {
          await appState.deleteRoutine(id: routineId)
          dismiss()
        }
      }
    } message: {
      Text("Its ticks, sessions and workouts are removed on every device.")
    }
    .sheet(isPresented: $editingRoutine) {
      if let routine {
        RoutineEditorSheet(routine: routine) { _, _, _ in }
          .withKind { title, schedule, timeOfDay, kind, _ in
            Task { await appState.saveRoutine(routine, title: title, schedule: schedule, timeOfDay: timeOfDay, kind: kind) }
          }
          .presentationDetents([.medium, .large])
      }
    }
  }

  private var startTitle: String {
    if case .open = appState.phoneWorkoutRequest(routineId: routineId) { return "Resume the workout" }
    return "Start a workout"
  }

  private func subtitle(_ routine: RoutineEntity?) -> String {
    guard let routine else { return "" }
    let time: String
    switch routine.timeOfDay {
    case .morning: time = "Morning"
    case .afternoon: time = "Afternoon"
    case .evening: time = "Evening"
    case .anytime: time = "Any time"
    }
    return "Workout · \(routine.schedule.title) · \(time)"
  }

  private func weekLine(_ summary: RoutineSummary) -> String {
    if let progress = summary.weekProgress { return "\(progress.done) of \(progress.target) this week" }
    return summary.today == .done ? "Done today" : "Not yet today"
  }
}

extension View {
  /// Pushed pages keep clear of the floating tab bar.
  func phonePushedPage() -> some View {
    toolbar(.hidden, for: .tabBar)
      .safeAreaInset(edge: .bottom, spacing: 0) { Color.clear.frame(height: PhoneTabBarMetrics.reserved) }
  }
}

private extension View {
  func gymRow() -> some View {
    listRowBackground(SerenityPalette.panelBackground)
      .listRowSeparatorTint(SerenityPalette.thinBorder)
  }
}

// MARK: - Session editor

private struct PhoneTargetEdit: Identifiable {
  let exercise: PlannedExercise
  var id: String { exercise.id }
}

struct PhoneSessionEditor: View {
  @EnvironmentObject private var appState: AppState
  @Environment(\.dismiss) private var dismiss
  let routineId: String
  let sessionId: String

  @State private var name = ""
  @State private var showPicker = false
  @State private var targetEdit: PhoneTargetEdit?
  @State private var confirmDelete = false
  @FocusState private var nameFocused: Bool

  var body: some View {
    let session = appState.routine(id: routineId)?.plan?.session(id: sessionId)
    List {
      Section {
        HStack {
          TextField("Session name", text: $name)
            .font(.system(size: 22, weight: .bold))
            .focused($nameFocused)
            .submitLabel(.done)
            .onSubmit(saveName)
          Image(systemName: "pencil")
            .foregroundStyle(SerenityPalette.textSecondary)
        }
        .frame(minHeight: 50)
        .gymRow()
      }
      Section {
        ForEach(session?.exercises ?? []) { exercise in
          HStack(spacing: 10) {
            ExerciseDrawingView(libraryId: exercise.libraryId, size: 40)
            VStack(alignment: .leading, spacing: 1) {
              Text(exercise.name)
                .font(.system(size: 15, weight: .medium))
              Text(ExerciseLibrary.shared.exercise(id: exercise.libraryId)?.detail ?? "Yours · no picture")
                .font(.system(size: 12.5))
                .foregroundStyle(SerenityPalette.textSecondary)
                .lineLimit(1)
            }
            Spacer(minLength: 4)
            Button(WorkoutFormat.target(exercise.sets, exercise.reps)) { targetEdit = PhoneTargetEdit(exercise: exercise) }
              .buttonStyle(WorkoutChipStyle(selected: false))
              .monospacedDigit()
              .accessibilityLabel("\(exercise.sets) sets of \(exercise.reps). Change")
          }
          .frame(minHeight: 50)
          .gymRow()
        }
        .onMove { source, destination in
          Task { await appState.updateSession(routineId: routineId, sessionId: sessionId) { $0.exercises.move(fromOffsets: source, toOffset: destination) } }
        }
        .onDelete { offsets in
          Task { await appState.updateSession(routineId: routineId, sessionId: sessionId) { $0.exercises.remove(atOffsets: offsets) } }
        }
        Button { showPicker = true } label: {
          Label("Add exercise", systemImage: "plus")
            .font(.system(size: 15, weight: .medium))
            .foregroundStyle(SerenityPalette.accent)
            .frame(maxWidth: .infinity, minHeight: 44)
        }
        .buttonStyle(.plain)
        .gymRow()
      } footer: {
        if session?.exercises.isEmpty == true {
          Text("A new session starts empty. Add the exercises you do, in order.")
        } else {
          Text("Hold and drag to reorder, swipe to remove, tap \"3 × 8\" to change it.")
        }
      }
      Section {
        Button("Duplicate session") {
          Task { await appState.duplicateSession(routineId: routineId, sessionId: sessionId) }
        }
        .foregroundStyle(SerenityPalette.textPrimary)
        .gymRow()
        Button {
          confirmDelete = true
        } label: {
          VStack(alignment: .leading, spacing: 1) {
            Text("Delete session")
              .font(.system(size: 15, weight: .medium))
            Text("Past workouts stay in History")
              .font(.system(size: 12.5))
              .foregroundStyle(SerenityPalette.textSecondary)
          }
          .foregroundStyle(SerenityPalette.attention)
        }
        .gymRow()
      }
    }
    .listStyle(.insetGrouped)
    .scrollContentBackground(.hidden)
    .background(SerenityPalette.windowBackground)
    .phonePushedPage()
    .navigationBarTitleDisplayMode(.inline)
    .toolbar {
      ToolbarItem(placement: .confirmationAction) {
        Button("Done") {
          saveName()
          dismiss()
        }
        .fontWeight(.semibold)
      }
    }
    .onAppear { name = session?.name ?? "" }
    .onChange(of: nameFocused) { _, focused in if !focused { saveName() } }
    .sheet(isPresented: $showPicker) {
      ExercisePickerView(mode: .add(to: session?.name ?? "session"), fitting: ExerciseCatalogue.areas(of: session?.exercises ?? []), present: Set(session?.exercises.map(\.key) ?? []), workouts: appState.workouts, plans: appState.routines.compactMap(\.plan)) { picked in
        showPicker = false
        Task {
          for exercise in picked { await appState.planExercise(exercise, routineId: routineId, sessionId: sessionId) }
        }
      } onCancel: { showPicker = false }
        .padding(.horizontal, 18)
        .padding(.top, 14)
        .presentationDragIndicator(.visible)
    }
    .sheet(item: $targetEdit) { target in
      PhoneTargetEditor(exercise: target.exercise) { updated in
        targetEdit = nil
        Task {
          await appState.updateSession(routineId: routineId, sessionId: sessionId) { session in
            guard let index = session.exercises.firstIndex(where: { $0.id == updated.id }) else { return }
            session.exercises[index] = updated
          }
        }
      }
      .presentationDetents([.height(320)])
    }
    .confirmationDialog("Delete \(session?.name ?? "session")?", isPresented: $confirmDelete, titleVisibility: .visible) {
      Button("Delete session", role: .destructive) {
        Task {
          await appState.deleteSession(routineId: routineId, sessionId: sessionId)
          dismiss()
        }
      }
    } message: {
      Text("Past workouts stay in History.")
    }
  }

  private func saveName() {
    let current = appState.routine(id: routineId)?.plan?.session(id: sessionId)?.name
    guard !name.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty, name != current else { return }
    Task { await appState.renameSession(routineId: routineId, sessionId: sessionId, name: name) }
  }
}

/// Sets, reps and the weight step for one exercise in a session.
private struct PhoneTargetEditor: View {
  let exercise: PlannedExercise
  let onSave: (PlannedExercise) -> Void
  @State private var draft: PlannedExercise

  init(exercise: PlannedExercise, onSave: @escaping (PlannedExercise) -> Void) {
    self.exercise = exercise
    self.onSave = onSave
    _draft = State(initialValue: exercise)
  }

  var body: some View {
    VStack(alignment: .leading, spacing: 14) {
      Text(exercise.name)
        .font(.system(size: 19, weight: .semibold))
      Stepper("\(draft.sets) sets", value: $draft.sets, in: 1...12)
      Stepper("\(draft.reps) reps", value: $draft.reps, in: 1...60)
      Stepper("Weight step \(WorkoutFormat.weight(draft.weightStep)) kg", value: $draft.weightStep, in: 0.5...20, step: 0.5)
      Button {
        onSave(draft)
      } label: {
        Text("Save").frame(maxWidth: .infinity, minHeight: 34)
      }
      .buttonStyle(SerenityPrimaryButtonStyle())
    }
    .font(.system(size: 15))
    .padding(20)
  }
}

// MARK: - History

struct PhoneWorkoutHistoryView: View {
  @EnvironmentObject private var appState: AppState
  let routineId: String

  var body: some View {
    let workouts = appState.workouts(routineId: routineId)
    let today = appState.workoutDayKey()
    let weeks = Dictionary(grouping: workouts) { weekStart($0.day) }.sorted { $0.key > $1.key }
    List {
      if workouts.isEmpty {
        Text("Workouts you log show up here.")
          .foregroundStyle(SerenityPalette.textSecondary)
          .gymRow()
      }
      if !workouts.isEmpty {
        Section {
          MuscleWeekPanel(week: MuscleWeek(workouts: workouts, today: today))
            .listRowInsets(EdgeInsets())
            .gymRow()
        }
      }
      if let lifts = liftLines(workouts, today: today), !lifts.isEmpty {
        Section("Heaviest set") {
          ForEach(lifts, id: \.name) { lift in
            HStack {
              Text(lift.name)
              Spacer()
              Text(lift.value)
                .monospacedDigit()
                .foregroundStyle(SerenityPalette.textSecondary)
            }
            .font(.system(size: 14))
            .gymRow()
          }
        }
      }
      ForEach(weeks, id: \.key) { week in
        Section(weekTitle(week.key)) {
          ForEach(week.value) { workout in
            NavigationLink {
              PhoneWorkoutDetailView(workoutId: workout.id)
            } label: {
              VStack(alignment: .leading, spacing: 1) {
                Text("\(workout.sessionName ?? "Workout") · \(WorkoutFormat.day(workout.day, today: today))")
                  .font(.system(size: 15, weight: .medium))
                Text(line(workout))
                  .font(.system(size: 12.5))
                  .foregroundStyle(SerenityPalette.textSecondary)
                  .monospacedDigit()
              }
            }
            .gymRow()
          }
        }
      }
    }
    .listStyle(.insetGrouped)
    .scrollContentBackground(.hidden)
    .background(SerenityPalette.windowBackground)
    .phonePushedPage()
    .navigationTitle("History")
    .navigationBarTitleDisplayMode(.inline)
  }

  private func line(_ workout: WorkoutEntity) -> String {
    var parts = [workout.loggedSetCount == 1 ? "1 set" : "\(workout.loggedSetCount) sets"]
    if let watch = workout.log.watch {
      parts.append("\(watch.minutes) min")
      if let bpm = watch.averageHeartRate { parts.append("\(Int(bpm.rounded())) bpm") }
    }
    return parts.joined(separator: " · ")
  }

  private func liftLines(_ workouts: [WorkoutEntity], today: String) -> [(name: String, value: String)]? {
    var best: [WorkoutExerciseKey: (name: String, set: LoggedSet)] = [:]
    for workout in workouts {
      for exercise in workout.log.exercises {
        guard let top = exercise.heaviestSet, top.weight > 0 else { continue }
        if let current = best[exercise.key], (current.set.weight, current.set.reps) >= (top.weight, top.reps) { continue }
        best[exercise.key] = (exercise.name, top)
      }
    }
    return best.values.sorted { $0.name < $1.name }.prefix(8).map { ($0.name, WorkoutFormat.set($0.set)) }
  }

  private func weekStart(_ day: String) -> String {
    guard let date = GoalReports.date(fromDayKey: day),
          let start = Calendar.current.dateInterval(of: .weekOfYear, for: date)?.start else { return day }
    return RoutineDay.key(for: start)
  }

  private func weekTitle(_ key: String) -> String {
    guard let date = GoalReports.date(fromDayKey: key) else { return key }
    return "Week of \(date.formatted(.dateTime.day().month(.abbreviated)))"
  }
}

struct PhoneWorkoutDetailView: View {
  @EnvironmentObject private var appState: AppState
  @Environment(\.dismiss) private var dismiss
  let workoutId: String
  @State private var confirmDelete = false

  var body: some View {
    let workout = appState.workouts.first { $0.id == workoutId }
    List {
      if let workout {
        if let watch = PhoneHealthLink.shared.numbers(for: workout) {
          PhoneWatchNumbersCard(numbers: watch)
            .listRowBackground(Color.clear)
            .listRowInsets(EdgeInsets())
        }
        ForEach(workout.log.exercises.filter { !$0.sets.isEmpty }) { exercise in
          Section(exercise.name) {
            ForEach(Array(exercise.sets.enumerated()), id: \.offset) { index, set in
              HStack {
                Text("Set \(index + 1)").foregroundStyle(SerenityPalette.textSecondary)
                Spacer()
                Text(WorkoutFormat.set(set)).monospacedDigit()
              }
              .font(.system(size: 14))
              .gymRow()
            }
          }
        }
        Section {
          Button("Delete workout", role: .destructive) { confirmDelete = true }
            .gymRow()
        } footer: {
          Text("The day's tick stays. Untick it from the routine if you want it gone too.")
        }
      }
    }
    .listStyle(.insetGrouped)
    .scrollContentBackground(.hidden)
    .background(SerenityPalette.windowBackground)
    .phonePushedPage()
    .navigationTitle(workout.map { "\($0.sessionName ?? "Workout") · \(WorkoutFormat.day($0.day, today: appState.workoutDayKey()))" } ?? "Workout")
    .navigationBarTitleDisplayMode(.inline)
    .confirmationDialog("Delete this workout?", isPresented: $confirmDelete, titleVisibility: .visible) {
      Button("Delete workout", role: .destructive) {
        Task {
          await appState.deleteWorkout(id: workoutId)
          dismiss()
        }
      }
    }
  }
}

#endif
