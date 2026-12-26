import Charts
import SwiftUI
import UniformTypeIdentifiers

/// A workout routine's page on the Mac: Plan, History and Progress.
struct GymPageView: View {
  enum Tab: String, CaseIterable, Identifiable {
    case plan = "Plan"
    case history = "History"
    case progress = "Progress"
    var id: String { rawValue }
  }

  @EnvironmentObject private var appState: AppState
  let routineId: String
  let onBack: () -> Void

  @State private var tab: Tab = .plan
  @State private var historySelection: String?

  var body: some View {
    let routine = appState.routine(id: routineId)
    let summary = appState.routineSummaries().first { $0.routine.id == routineId }
    VStack(alignment: .leading, spacing: 16) {
      if appState.settings.backendProfile != .sqliteLocal {
        Text(AppState.routinesNeedLocalStorageMessage)
          .font(SerenityType.body)
          .foregroundStyle(SerenityPalette.textSecondary)
          .padding(14)
          .frame(maxWidth: .infinity, alignment: .leading)
          .gymPanel()
      }
      HStack(spacing: 4) {
        Button("Routines", action: onBack)
          .buttonStyle(.plain)
          .foregroundStyle(SerenityPalette.accent)
          .hoverCursor(.pointingHand)
        Image(systemName: "chevron.right")
          .font(SerenityType.scaledSystem(size: 10, weight: .semibold))
        Text(routine?.title ?? "Workout")
      }
      .font(SerenityType.scaledSystem(size: 12.5, weight: .regular))
      .foregroundStyle(SerenityPalette.textSecondary)

      HStack(alignment: .center, spacing: 12) {
        Text(routine?.title ?? "Workout")
          .font(SerenityType.scaledSystem(size: 26, weight: .semibold))
        if let routine {
          ForEach(chips(routine), id: \.self) { chip in
            Text(chip)
              .font(SerenityType.scaledSystem(size: 12.5, weight: .medium))
              .padding(.horizontal, 10)
              .frame(height: 26)
              .background(SerenityPalette.panelBackgroundRaised, in: RoundedRectangle(cornerRadius: 8, style: .continuous))
              .overlay(RoundedRectangle(cornerRadius: 8, style: .continuous).stroke(SerenityPalette.thinBorder, lineWidth: 1))
          }
        }
        Spacer(minLength: 8)
        if let summary {
          GymWeekDots(marks: summary.lastSevenDays)
          Text(weekLine(summary))
            .font(SerenityType.bodyMedium)
            .monospacedDigit()
        }
      }

      HStack(spacing: 12) {
        HStack(spacing: 6) {
          ForEach(Tab.allCases) { item in
            Button(item.rawValue) { tab = item }
              .buttonStyle(GymTabStyle(selected: tab == item))
              .hoverCursor(.pointingHand)
          }
        }
        if tab == .plan {
          Text("Drag a session to reorder it. You choose which one to do when you start.")
            .font(SerenityType.scaledSystem(size: 12.5, weight: .regular))
            .foregroundStyle(SerenityPalette.textSecondary)
        }
        Spacer()
      }

      switch tab {
      case .plan:
        GymPlanTab(routineId: routineId)
      case .history:
        GymHistoryTab(routineId: routineId, selection: $historySelection)
      case .progress:
        GymProgressTab(routineId: routineId) { workoutId in
          historySelection = workoutId
          tab = .history
        }
      }
    }
  }

  private func chips(_ routine: RoutineEntity) -> [String] {
    ["Workout", routine.schedule.title, routine.timeOfDay.rawValue.capitalizedFirst.replacingOccurrences(of: "Anytime", with: "Any time")]
  }

  private func weekLine(_ summary: RoutineSummary) -> String {
    let streak = summary.streak > 0 ? " · \(summary.streakLabel)" : ""
    if let progress = summary.weekProgress { return "\(progress.done) of \(progress.target) this week\(streak)" }
    return summary.streakLabel
  }
}

struct GymWeekDots: View {
  let marks: [RoutineDayMark]

  var body: some View {
    HStack(spacing: 3) {
      ForEach(Array(marks.enumerated()), id: \.offset) { _, mark in
        RoundedRectangle(cornerRadius: 2, style: .continuous)
          .fill(mark == .done ? SerenityPalette.routineAccent : mark == .open ? Color.clear : SerenityPalette.border)
          .overlay(RoundedRectangle(cornerRadius: 2).strokeBorder(mark == .open ? SerenityPalette.textSecondary.opacity(0.6) : .clear, lineWidth: 1))
          .frame(width: 8, height: 8)
      }
    }
    .accessibilityHidden(true)
  }
}

private struct GymTabStyle: ButtonStyle {
  let selected: Bool

  func makeBody(configuration: Configuration) -> some View {
    configuration.label
      .font(SerenityType.bodyMedium)
      .padding(.horizontal, 13)
      .padding(.vertical, 6)
      .foregroundStyle(selected ? SerenityPalette.textPrimary : SerenityPalette.textSecondary)
      .background(selected ? SerenityPalette.activeItemBackground : SerenityPalette.panelBackgroundRaised, in: RoundedRectangle(cornerRadius: 10, style: .continuous))
      .overlay(RoundedRectangle(cornerRadius: 10, style: .continuous).stroke(selected ? SerenityPalette.border : SerenityPalette.thinBorder, lineWidth: 1))
      .opacity(configuration.isPressed ? 0.8 : 1)
  }
}

extension View {
  func gymPanel(cornerRadius: CGFloat = 14) -> some View {
    background(SerenityPalette.panelBackground, in: RoundedRectangle(cornerRadius: cornerRadius, style: .continuous))
      .overlay(RoundedRectangle(cornerRadius: cornerRadius, style: .continuous).stroke(SerenityPalette.border, lineWidth: 1))
  }
}

// MARK: - Plan

private enum GymPickerTarget: Identifiable {
  case add(sessionId: String)
  case swap(sessionId: String, exercise: PlannedExercise)

  var id: String {
    switch self {
    case .add(let id): return "add-\(id)"
    case .swap(let id, let exercise): return "swap-\(id)-\(exercise.id)"
    }
  }
}

private struct GymSelection: Equatable {
  var sessionId: String
  var exerciseId: String
}

private struct GymPlanTab: View {
  @EnvironmentObject private var appState: AppState
  let routineId: String

  @State private var selection: GymSelection?
  @State private var pickerTarget: GymPickerTarget?
  @State private var renaming: WorkoutSession?
  @State private var renameText = ""
  @State private var deleting: WorkoutSession?

  var body: some View {
    let sessions = appState.routine(id: routineId)?.plan?.sessions ?? []
    VStack(alignment: .leading, spacing: 10) {
      HStack(alignment: .top, spacing: 12) {
        ScrollView(.horizontal) {
          HStack(alignment: .top, spacing: 12) {
            ForEach(sessions) { session in
              column(session)
                .frame(width: 214)
                .onDrag { NSItemProvider(object: "session:\(session.id)" as NSString) }
                .onDrop(of: [UTType.text], delegate: GymSessionDrop(target: session.id, sessions: sessions) { from, to in
                  Task { await appState.moveSessions(routineId: routineId, from: IndexSet(integer: from), to: to) }
                })
            }
            Button {
              Task { await appState.createSession(routineId: routineId, name: "New session") }
            } label: {
              VStack(spacing: 6) {
                Image(systemName: "plus")
                  .font(SerenityType.scaledSystem(size: 18, weight: .regular))
                Text("New session")
                  .font(SerenityType.scaledSystem(size: 12.5, weight: .medium))
              }
              .foregroundStyle(SerenityPalette.accent)
              .frame(width: 96, height: 150)
              .overlay(RoundedRectangle(cornerRadius: 14, style: .continuous).strokeBorder(SerenityPalette.border, style: StrokeStyle(lineWidth: 1.5, dash: [5, 4])))
              .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .hoverCursor(.pointingHand)
          }
          .padding(.bottom, 8)
        }
        inspector
          .frame(width: selectedMovement == nil ? 230 : 452)
      }
      Text(sessions.isEmpty ? "A new session starts empty. Add the exercises you do, in order." : "The three dots on a session rename, duplicate or delete it. Drag an exercise to reorder it.")
        .font(SerenityType.scaledSystem(size: 12.5, weight: .regular))
        .foregroundStyle(SerenityPalette.textSecondary)
    }
    .sheet(item: $pickerTarget) { target in
      picker(target)
        .padding(20)
        .frame(width: 520, height: 620)
    }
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
    .confirmationDialog("Delete \(deleting?.name ?? "session")?", isPresented: Binding(get: { deleting != nil }, set: { if !$0 { deleting = nil } })) {
      Button("Delete session", role: .destructive) {
        if let session = deleting {
          if selection?.sessionId == session.id { selection = nil }
          Task { await appState.deleteSession(routineId: routineId, sessionId: session.id) }
        }
        deleting = nil
      }
    } message: {
      Text("Past workouts stay in History.")
    }
  }

  private func column(_ session: WorkoutSession) -> some View {
    VStack(alignment: .leading, spacing: 0) {
      HStack {
        Text(session.name)
          .font(SerenityType.scaledSystem(size: 14, weight: .semibold))
          .lineLimit(1)
        Spacer()
        Menu {
          Button("Rename") {
            renameText = session.name
            renaming = session
          }
          Button("Duplicate") { Task { await appState.duplicateSession(routineId: routineId, sessionId: session.id) } }
          Divider()
          Button("Delete", role: .destructive) { deleting = session }
        } label: {
          Image(systemName: "ellipsis")
            .foregroundStyle(SerenityPalette.textSecondary)
            .frame(width: 24, height: 24)
            .contentShape(Rectangle())
        }
        .menuStyle(.borderlessButton)
        .menuIndicator(.hidden)
        .fixedSize()
        .accessibilityLabel("More for \(session.name)")
      }
      .padding(.horizontal, 12)
      .padding(.vertical, 10)
      Text(lastLine(session))
        .font(SerenityType.scaledSystem(size: 12, weight: .regular))
        .foregroundStyle(SerenityPalette.textSecondary)
        .padding(.horizontal, 12)
        .padding(.bottom, 8)
      ForEach(session.exercises) { exercise in
        let selected = selection == GymSelection(sessionId: session.id, exerciseId: exercise.id)
        VStack(alignment: .leading, spacing: 1) {
          Text(exercise.name)
            .font(SerenityType.scaledSystem(size: 13, weight: .medium))
          Text(targetLine(exercise))
            .font(SerenityType.scaledSystem(size: 12, weight: .regular))
            .foregroundStyle(SerenityPalette.textSecondary)
            .monospacedDigit()
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 8)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(selected ? SerenityPalette.activeItemBackground : Color.clear)
        .overlay(alignment: .top) { Rectangle().fill(SerenityPalette.thinBorder).frame(height: 1) }
        .contentShape(Rectangle())
        .onTapGesture { selection = GymSelection(sessionId: session.id, exerciseId: exercise.id) }
        .accessibilityAddTraits(.isButton)
        .onDrag { NSItemProvider(object: "exercise:\(session.id):\(exercise.id)" as NSString) }
        .onDrop(of: [UTType.text], delegate: GymExerciseDrop(sessionId: session.id, target: exercise.id, exercises: session.exercises) { from, to in
          Task { await appState.updateSession(routineId: routineId, sessionId: session.id) { $0.exercises.move(fromOffsets: IndexSet(integer: from), toOffset: to) } }
        })
      }
      Button("Add exercise") { pickerTarget = .add(sessionId: session.id) }
        .buttonStyle(.plain)
        .font(SerenityType.scaledSystem(size: 13, weight: .medium))
        .foregroundStyle(SerenityPalette.accent)
        .padding(.horizontal, 12)
        .padding(.vertical, 9)
        .frame(maxWidth: .infinity, alignment: .leading)
        .overlay(alignment: .top) { Rectangle().fill(SerenityPalette.thinBorder).frame(height: 1) }
        .hoverCursor(.pointingHand)
    }
    .gymPanel()
  }

  private func lastLine(_ session: WorkoutSession) -> String {
    let today = appState.workoutDayKey()
    guard let last = WorkoutLogic.lastDoneDay(sessionId: session.id, routineId: routineId, in: appState.workouts) else { return "not done yet" }
    let label = WorkoutFormat.day(last, today: today)
    return last == today ? "done today" : label == "yesterday" ? "yesterday" : "last \(label)"
  }

  private func targetLine(_ exercise: PlannedExercise) -> String {
    let target = WorkoutFormat.target(exercise.sets, exercise.reps)
    let key = WorkoutExerciseKey(libraryId: exercise.libraryId, name: exercise.name)
    if let last = WorkoutLogic.lastTime(of: key, before: "9999-12-31", in: appState.workouts), let top = last.sets.map(\.weight).max(), top > 0 {
      return "\(target) · \(WorkoutFormat.weight(top)) kg"
    }
    return exercise.libraryId == nil ? "\(target) · yours" : target
  }

  private var selectedMovement: MovementEntry? {
    let session = selection.flatMap { appState.routine(id: routineId)?.plan?.session(id: $0.sessionId) }
    return MovementLibrary.shared.entry(libraryId: session?.exercises.first { $0.id == selection?.exerciseId }?.libraryId)
  }

  private func lastWeight(_ exercise: PlannedExercise) -> Double? {
    WorkoutLogic.lastTime(of: WorkoutExerciseKey(libraryId: exercise.libraryId, name: exercise.name), before: "9999-12-31", in: appState.workouts)?.sets.map(\.weight).max()
  }

  /// "Last 82.5 kg: 20 kg bar, 20, 10 and 1.25 on each side".
  private func lastLoad(_ kg: Double) -> String {
    let caption = selectedMovement.flatMap { MovementLibrary.shared.mount(clip: $0.id) }.flatMap { MovementPlates.caption($0, kg: kg) }
    return "Last \(WorkoutFormat.weight(kg)) kg" + (caption.map { ": \($0)" } ?? "")
  }

  @ViewBuilder private var inspector: some View {
    let session = selection.flatMap { appState.routine(id: routineId)?.plan?.session(id: $0.sessionId) }
    let exercise = session?.exercises.first { $0.id == selection?.exerciseId }
    VStack(alignment: .leading, spacing: 10) {
      if let session, let exercise {
        let kg = lastWeight(exercise)
        if let movement = selectedMovement {
          MovementFormView(movement: movement, kg: kg, height: 372)
            .id(movement.id)
        } else {
          ExerciseDrawingView(libraryId: exercise.libraryId, size: 140, height: 140, animated: true)
        }
        VStack(alignment: .leading, spacing: 2) {
          Text(exercise.name)
            .font(SerenityType.scaledSystem(size: 15, weight: .semibold))
          Group {
            if let entry = ExerciseLibrary.shared.exercise(id: exercise.libraryId) { exerciseMusclesText(entry) } else { Text("Yours · no picture") }
          }
            .font(SerenityType.scaledSystem(size: 12.5, weight: .regular))
            .foregroundStyle(SerenityPalette.textSecondary)
          if let kg, kg > 0 {
            Text(lastLoad(kg))
              .font(SerenityType.scaledSystem(size: 12.5, weight: .regular))
              .foregroundStyle(SerenityPalette.textSecondary)
              .monospacedDigit()
          }
        }
        // Side by side under a wide stage, so they stay in view.
        let steppers = selectedMovement == nil ? AnyLayout(VStackLayout(spacing: 0)) : AnyLayout(HStackLayout(spacing: 14))
        steppers {
          inspectorStepper("Sets", value: "\(exercise.sets)", change: change(session, exercise) { $0.sets = max(1, min(12, $0.sets + $1)) })
          inspectorStepper("Reps", value: "\(exercise.reps)", change: change(session, exercise) { $0.reps = max(1, min(60, $0.reps + $1)) })
          inspectorStepper("Weight step", value: "\(WorkoutFormat.weight(exercise.weightStep)) kg", change: change(session, exercise) { $0.weightStep = max(0.5, min(20, $0.weightStep + Double($1) * 0.5)) })
        }
        HStack(spacing: 6) {
          Button { pickerTarget = .swap(sessionId: session.id, exercise: exercise) } label: { Text("Swap").frame(maxWidth: .infinity) }
            .buttonStyle(SerenitySecondaryButtonStyle())
          Button {
            selection = nil
            Task { await appState.updateSession(routineId: routineId, sessionId: session.id) { $0.exercises.removeAll { $0.id == exercise.id } } }
          } label: { Text("Remove").frame(maxWidth: .infinity) }
            .buttonStyle(SerenitySecondaryButtonStyle())
        }
        ForEach(ExerciseLibrary.shared.exercise(id: exercise.libraryId)?.credits ?? [], id: \.self) { line in
          Text(line)
            .font(SerenityType.scaledSystem(size: 10.5, weight: .regular))
            .foregroundStyle(SerenityPalette.textSecondary)
        }
      } else {
        Text("Pick an exercise to see how it moves, its sets and reps.")
          .font(SerenityType.body)
          .foregroundStyle(SerenityPalette.textSecondary)
          .frame(maxWidth: .infinity, minHeight: 140)
          .multilineTextAlignment(.center)
      }
    }
    .padding(12)
    .gymPanel()
  }

  private func inspectorStepper(_ label: String, value: String, change: @escaping (Int) -> Void) -> some View {
    HStack(spacing: selectedMovement == nil ? nil : 4) {
      Text(label)
        .foregroundStyle(SerenityPalette.textSecondary)
        .lineLimit(1)
        .minimumScaleFactor(0.8)
      Spacer(minLength: 0)
      Button { change(-1) } label: { Image(systemName: "minus") }
        .buttonStyle(.borderless)
        .accessibilityLabel("Less \(label.lowercased())")
      Text(value)
        .fontWeight(.semibold)
        .monospacedDigit()
        .lineLimit(1)
        .fixedSize()
        .frame(minWidth: selectedMovement == nil ? 44 : 20)
      Button { change(1) } label: { Image(systemName: "plus") }
        .buttonStyle(.borderless)
        .accessibilityLabel("More \(label.lowercased())")
    }
    .font(SerenityType.scaledSystem(size: 13.5, weight: .regular))
    .frame(minHeight: 36)
    .overlay(alignment: .top) { Rectangle().fill(SerenityPalette.thinBorder).frame(height: 1) }
  }

  private func change(_ session: WorkoutSession, _ exercise: PlannedExercise, _ update: @escaping (inout PlannedExercise, Int) -> Void) -> (Int) -> Void {
    { delta in
      Task {
        await appState.updateSession(routineId: routineId, sessionId: session.id) { session in
          guard let index = session.exercises.firstIndex(where: { $0.id == exercise.id }) else { return }
          update(&session.exercises[index], delta)
        }
      }
    }
  }

  @ViewBuilder private func picker(_ target: GymPickerTarget) -> some View {
    let plans = appState.routines.compactMap(\.plan)
    switch target {
    case .add(let sessionId):
      ExercisePickerView(title: "Add exercise", workouts: appState.workouts, plans: plans) { picked in
        pickerTarget = nil
        Task {
          await appState.updateSession(routineId: routineId, sessionId: sessionId) {
            $0.exercises.append(PlannedExercise(libraryId: picked.libraryId, name: picked.name))
          }
        }
      } onCancel: { pickerTarget = nil }
    case .swap(let sessionId, let exercise):
      ExercisePickerView(title: "Swap \(exercise.name)", baseLibraryId: exercise.libraryId, workouts: appState.workouts, plans: plans) { picked in
        pickerTarget = nil
        Task {
          await appState.updateSession(routineId: routineId, sessionId: sessionId) { session in
            guard let index = session.exercises.firstIndex(where: { $0.id == exercise.id }) else { return }
            session.exercises[index].libraryId = picked.libraryId
            session.exercises[index].name = picked.name
          }
        }
      } onCancel: { pickerTarget = nil }
    }
  }
}

/// Dropping a dragged session onto another moves it there.
private struct GymSessionDrop: DropDelegate {
  let target: String
  let sessions: [WorkoutSession]
  let move: (Int, Int) -> Void

  func performDrop(info: DropInfo) -> Bool {
    guard let provider = info.itemProviders(for: [UTType.text]).first else { return false }
    _ = provider.loadObject(ofClass: NSString.self) { object, _ in
      guard let text = object as? String, text.hasPrefix("session:") else { return }
      let id = String(text.dropFirst("session:".count))
      DispatchQueue.main.async {
        guard let from = sessions.firstIndex(where: { $0.id == id }), let to = sessions.firstIndex(where: { $0.id == target }), from != to else { return }
        move(from, to > from ? to + 1 : to)
      }
    }
    return true
  }
}

private struct GymExerciseDrop: DropDelegate {
  let sessionId: String
  let target: String
  let exercises: [PlannedExercise]
  let move: (Int, Int) -> Void

  func performDrop(info: DropInfo) -> Bool {
    guard let provider = info.itemProviders(for: [UTType.text]).first else { return false }
    _ = provider.loadObject(ofClass: NSString.self) { object, _ in
      guard let text = object as? String else { return }
      let parts = text.split(separator: ":").map(String.init)
      guard parts.count == 3, parts[0] == "exercise", parts[1] == sessionId else { return }
      DispatchQueue.main.async {
        guard let from = exercises.firstIndex(where: { $0.id == parts[2] }), let to = exercises.firstIndex(where: { $0.id == target }), from != to else { return }
        move(from, to > from ? to + 1 : to)
      }
    }
    return true
  }
}

// MARK: - History

private struct GymHistoryTab: View {
  @EnvironmentObject private var appState: AppState
  let routineId: String
  @Binding var selection: String?

  @State private var addingPast = false

  var body: some View {
    let workouts = appState.workouts(routineId: routineId)
    let today = appState.workoutDayKey()
    let weeks = Dictionary(grouping: workouts) { WorkoutProgress.weekStart(of: $0.day) ?? .distantPast }.sorted { $0.key > $1.key }
    HStack(alignment: .top, spacing: 16) {
      VStack(alignment: .leading, spacing: 10) {
        Button {
          addingPast = true
        } label: {
          Label("Add a past workout", systemImage: "plus")
        }
        .buttonStyle(SerenitySecondaryButtonStyle())
        .hoverCursor(.pointingHand)
        if workouts.isEmpty {
          Text("Workouts you log show up here, grouped by week.")
            .font(SerenityType.body)
            .foregroundStyle(SerenityPalette.textSecondary)
        }
        ForEach(weeks, id: \.key) { week in
          VStack(alignment: .leading, spacing: 0) {
            Text("WEEK OF \(week.key.formatted(.dateTime.day().month(.abbreviated)).uppercased())")
              .font(SerenityType.scaledSystem(size: 11, weight: .semibold))
              .tracking(0.8)
              .foregroundStyle(SerenityPalette.textSecondary)
              .padding(.horizontal, 12)
              .padding(.vertical, 8)
            ForEach(week.value) { workout in
              Button {
                selection = workout.id
              } label: {
                VStack(alignment: .leading, spacing: 1) {
                  Text("\(workout.sessionName ?? "Workout") · \(WorkoutFormat.day(workout.day, today: today))")
                    .font(SerenityType.scaledSystem(size: 13, weight: .medium))
                    .foregroundStyle(SerenityPalette.textPrimary)
                  Text(GymFormat.line(workout))
                    .font(SerenityType.scaledSystem(size: 12, weight: .regular))
                    .foregroundStyle(SerenityPalette.textSecondary)
                    .monospacedDigit()
                }
                .padding(.horizontal, 12)
                .padding(.vertical, 8)
                .frame(maxWidth: .infinity, alignment: .leading)
                .background(selection == workout.id ? SerenityPalette.activeItemBackground : Color.clear)
                .overlay(alignment: .top) { Rectangle().fill(SerenityPalette.thinBorder).frame(height: 1) }
                .contentShape(Rectangle())
              }
              .buttonStyle(.plain)
            }
          }
          .gymPanel()
        }
      }
      .frame(width: 290)

      if let selection, let workout = workouts.first(where: { $0.id == selection }) {
        GymWorkoutEditor(workout: workout) { self.selection = nil }
          .id(workout.id)
      } else {
        Text("Pick a workout to see and fix its sets.")
          .font(SerenityType.body)
          .foregroundStyle(SerenityPalette.textSecondary)
          .frame(maxWidth: .infinity, minHeight: 200)
          .gymPanel()
      }
    }
    .sheet(isPresented: $addingPast) {
      GymAddPastWorkout(routineId: routineId) { id in
        addingPast = false
        if let id { selection = id }
      }
      .padding(20)
      .frame(width: 380)
    }
  }
}

/// A hairline across every column of a Grid.
private struct GridRowDivider: View {
  var body: some View {
    Rectangle()
      .fill(SerenityPalette.thinBorder)
      .frame(height: 1)
      .gridCellUnsizedAxes(.horizontal)
  }
}

enum GymFormat {
  /// "13 sets · 52 min · 118 bpm".
  static func line(_ workout: WorkoutEntity) -> String {
    var parts = [workout.loggedSetCount == 1 ? "1 set" : "\(workout.loggedSetCount) sets"]
    if let watch = workout.log.watch {
      parts.append("\(watch.minutes) min")
      if let bpm = watch.averageHeartRate { parts.append("\(Int(bpm.rounded())) bpm") }
    } else if let start = workout.startedAt, let end = workout.endedAt {
      parts.append("\(max(Int((end.timeIntervalSince(start) / 60).rounded()), 0)) min")
    }
    return parts.joined(separator: " · ")
  }
}

/// A plain table of one workout's sets, edited in place and saved together.
private struct GymWorkoutEditor: View {
  @EnvironmentObject private var appState: AppState
  let workout: WorkoutEntity
  let onDeleted: () -> Void

  @State private var draft: WorkoutEntity
  @State private var adding = false
  @State private var confirmDelete = false

  init(workout: WorkoutEntity, onDeleted: @escaping () -> Void) {
    self.workout = workout
    self.onDeleted = onDeleted
    _draft = State(initialValue: workout)
  }

  var body: some View {
    VStack(alignment: .leading, spacing: 12) {
      HStack(alignment: .firstTextBaseline) {
        TextField("Session", text: Binding(get: { draft.sessionName ?? "" }, set: { draft.sessionName = $0.isEmpty ? nil : $0 }))
          .font(SerenityType.scaledSystem(size: 17, weight: .semibold))
          .textFieldStyle(.plain)
        Text(GoalReports.date(fromDayKey: draft.day)?.formatted(date: .complete, time: .omitted) ?? draft.day)
          .font(SerenityType.body)
          .foregroundStyle(SerenityPalette.textSecondary)
      }
      if let watch = draft.log.watch {
        HStack(spacing: 18) {
          Label("\(watch.minutes) min, \(watch.start.formatted(date: .omitted, time: .shortened)) to \(watch.end.formatted(date: .omitted, time: .shortened))", systemImage: "applewatch")
          if let bpm = watch.averageHeartRate {
            Text("\(Int(bpm.rounded())) bpm average" + (watch.peakHeartRate.map { ", peak \(Int($0.rounded()))" } ?? ""))
          }
          if let kcal = watch.activeCalories { Text("\(Int(kcal.rounded())) kcal active") }
        }
        .font(SerenityType.scaledSystem(size: 12.5, weight: .regular))
        .foregroundStyle(SerenityPalette.textSecondary)
      }
      VStack(alignment: .leading, spacing: 0) {
        Grid(alignment: .leading, horizontalSpacing: 14, verticalSpacing: 0) {
          GridRow {
            ForEach(["EXERCISE", "SET", "KG", "REPS", ""], id: \.self) { title in
              Text(title)
                .font(SerenityType.scaledSystem(size: 11, weight: .semibold))
                .tracking(0.7)
                .foregroundStyle(SerenityPalette.textSecondary)
            }
          }
          .padding(.vertical, 8)
          ForEach(draft.log.exercises.indices, id: \.self) { exerciseIndex in
            let exercise = draft.log.exercises[exerciseIndex]
            GridRowDivider()
            ForEach(exercise.sets.indices, id: \.self) { setIndex in
              GridRow {
                Text(setIndex == 0 ? exercise.name : "")
                  .font(SerenityType.scaledSystem(size: 13, weight: .medium))
                Text("\(setIndex + 1)").monospacedDigit().foregroundStyle(SerenityPalette.textSecondary)
                TextField("0", value: $draft.log.exercises[exerciseIndex].sets[setIndex].weight, format: .number.precision(.fractionLength(0...2)))
                  .textFieldStyle(.roundedBorder)
                  .frame(width: 70)
                TextField("0", value: $draft.log.exercises[exerciseIndex].sets[setIndex].reps, format: .number)
                  .textFieldStyle(.roundedBorder)
                  .frame(width: 56)
                Button {
                  draft.log.exercises[exerciseIndex].sets.remove(at: setIndex)
                } label: { Image(systemName: "minus.circle") }
                  .buttonStyle(.borderless)
                  .accessibilityLabel("Remove set \(setIndex + 1) of \(exercise.name)")
              }
              .padding(.vertical, 5)
            }
            GridRow {
              Text(exercise.sets.isEmpty ? exercise.name : "")
                .font(SerenityType.scaledSystem(size: 13, weight: .medium))
              Button("Add set") {
                let last = draft.log.exercises[exerciseIndex].sets.last ?? LoggedSet(weight: 0, reps: exercise.targetReps)
                draft.log.exercises[exerciseIndex].sets.append(last)
              }
              .buttonStyle(.plain)
              .foregroundStyle(SerenityPalette.accent)
              .gridCellColumns(3)
              Button {
                draft.log.exercises.remove(at: exerciseIndex)
              } label: { Image(systemName: "trash") }
                .buttonStyle(.borderless)
                .foregroundStyle(SerenityPalette.textSecondary)
                .accessibilityLabel("Remove \(exercise.name)")
            }
            .font(SerenityType.scaledSystem(size: 12.5, weight: .medium))
            .padding(.vertical, 6)
          }
        }
        .padding(.horizontal, 14)
        Button("Add exercise") { adding = true }
          .buttonStyle(.plain)
          .foregroundStyle(SerenityPalette.accent)
          .font(SerenityType.bodyMedium)
          .padding(14)
      }
      .gymPanel()
      TextField("Note", text: $draft.note, axis: .vertical)
        .textFieldStyle(.plain)
        .serenityInputField()
      HStack {
        Button("Delete workout", role: .destructive) { confirmDelete = true }
          .buttonStyle(.borderless)
        Spacer()
        Button("Discard") { draft = workout }
          .buttonStyle(SerenitySecondaryButtonStyle())
          .disabled(draft == workout)
        Button("Save changes") {
          Task { await appState.saveWorkout(draft) }
        }
        .buttonStyle(SerenityPrimaryButtonStyle())
        .disabled(draft == workout)
        .keyboardShortcut("s", modifiers: .command)
      }
    }
    .padding(16)
    .gymPanel()
    .frame(maxWidth: .infinity, alignment: .topLeading)
    .onChange(of: workout) { _, updated in
      // Pulled or saved elsewhere: start again from the stored copy when there is nothing unsaved.
      if draft.updatedAt <= updated.updatedAt { draft = updated }
    }
    .sheet(isPresented: $adding) {
      ExercisePickerView(title: "Add exercise", workouts: appState.workouts, plans: appState.routines.compactMap(\.plan)) { picked in
        adding = false
        draft.log.exercises.append(LoggedExercise(libraryId: picked.libraryId, name: picked.name, targetSets: 3, targetReps: 10, sets: [LoggedSet(weight: 0, reps: 10)]))
      } onCancel: { adding = false }
        .padding(20)
        .frame(width: 520, height: 620)
    }
    .confirmationDialog("Delete this workout?", isPresented: $confirmDelete) {
      Button("Delete workout", role: .destructive) {
        Task {
          await appState.deleteWorkout(id: workout.id)
          onDeleted()
        }
      }
    } message: {
      Text("The day's tick stays.")
    }
  }
}

private struct GymAddPastWorkout: View {
  @EnvironmentObject private var appState: AppState
  let routineId: String
  let onDone: (String?) -> Void

  @State private var date = Calendar.current.date(byAdding: .day, value: -1, to: Date()) ?? Date()
  @State private var sessionId: String?

  var body: some View {
    let sessions = appState.routine(id: routineId)?.plan?.sessions ?? []
    VStack(alignment: .leading, spacing: 14) {
      Text("Add a past workout")
        .font(SerenityType.sectionTitle)
      DatePicker("Day", selection: $date, in: ...Date(), displayedComponents: .date)
      Picker("Session", selection: $sessionId) {
        Text("No session").tag(String?.none)
        ForEach(sessions) { session in
          Text(session.name).tag(Optional(session.id))
        }
      }
      Text("Past days keep their tick as it is; only today's log ticks the routine.")
        .font(SerenityType.caption)
        .foregroundStyle(SerenityPalette.textSecondary)
      HStack {
        Spacer()
        Button("Cancel") { onDone(nil) }
          .buttonStyle(SerenitySecondaryButtonStyle())
        Button("Add") {
          Task { onDone(await appState.addPastWorkout(routineId: routineId, day: RoutineDay.key(for: date), sessionId: sessionId)) }
        }
        .buttonStyle(SerenityPrimaryButtonStyle())
        .keyboardShortcut(.defaultAction)
      }
    }
  }
}

// MARK: - Progress

private struct GymProgressTab: View {
  @EnvironmentObject private var appState: AppState
  let routineId: String
  let openWorkout: (String) -> Void

  @State private var liftKey: WorkoutExerciseKey?

  var body: some View {
    let workouts = appState.workouts(routineId: routineId)
    let today = appState.workoutDayKey()
    let lifts = WorkoutProgress.lifts(workouts: workouts, today: today)
    let selected = lifts.first { $0.key == liftKey } ?? lifts.first
    HStack(alignment: .top, spacing: 16) {
      VStack(alignment: .leading, spacing: 16) {
        MuscleWeekPanel(week: MuscleWeek(workouts: workouts, today: today))
          .gymPanel()
        if let selected {
          chartPanel(selected, lifts: lifts, workouts: workouts, today: today)
          liftsTable(lifts, today: today)
        } else {
          Text("Log a few workouts with weights and each lift gets its own chart here.")
            .font(SerenityType.body)
            .foregroundStyle(SerenityPalette.textSecondary)
            .frame(maxWidth: .infinity, minHeight: 200)
            .gymPanel()
        }
      }
      VStack(alignment: .leading, spacing: 16) {
        visitsPanel(today: today)
        recentPanel(workouts, today: today)
      }
      .frame(width: 290)
    }
  }

  private func chartPanel(_ lift: WorkoutProgress.LiftRow, lifts: [WorkoutProgress.LiftRow], workouts: [WorkoutEntity], today: String) -> some View {
    let points = WorkoutProgress.weekly(lift.key, workouts: workouts, today: today)
    let firstDone = points.first { $0.weight != nil }
    return VStack(alignment: .leading, spacing: 6) {
      HStack(alignment: .top) {
        VStack(alignment: .leading, spacing: 6) {
          Menu {
            ForEach(lifts, id: \.key) { row in
              Button(row.name) { liftKey = row.key }
            }
          } label: {
            Text(lift.name)
          }
          .fixedSize()
          Text("Heaviest set each week · last 12 weeks")
            .font(SerenityType.scaledSystem(size: 12.5, weight: .regular))
            .foregroundStyle(SerenityPalette.textSecondary)
        }
        Spacer()
        VStack(alignment: .trailing, spacing: 1) {
          Text("\(WorkoutFormat.weight(lift.heaviest.weight)) kg")
            .font(SerenityType.scaledSystem(size: 26, weight: .semibold))
            .monospacedDigit()
          if let change = lift.change, let first = firstDone {
            Text(change > 0 ? "up \(WorkoutFormat.weight(change)) kg since \(first.weekStart.formatted(.dateTime.day().month(.abbreviated)))" : change < 0 ? "down \(WorkoutFormat.weight(-change)) kg" : "same as \(first.weekStart.formatted(.dateTime.day().month(.abbreviated)))")
              .font(SerenityType.scaledSystem(size: 12.5, weight: .regular))
              .foregroundStyle(SerenityPalette.textSecondary)
          }
        }
      }
      Chart {
        ForEach(points.filter { $0.weight != nil }, id: \.weekStart) { point in
          LineMark(x: .value("Week", point.weekStart), y: .value("kg", point.weight ?? 0))
            .foregroundStyle(SerenityPalette.accent)
            .interpolationMethod(.linear)
          PointMark(x: .value("Week", point.weekStart), y: .value("kg", point.weight ?? 0))
            .foregroundStyle(SerenityPalette.accent)
            .accessibilityLabel("Week of \(point.weekStart.formatted(.dateTime.day().month()))")
            .accessibilityValue("\(WorkoutFormat.weight(point.weight ?? 0)) kg")
        }
      }
      .chartXScale(domain: (points.first?.weekStart ?? Date())...(points.last?.weekStart ?? Date()))
      .chartYScale(domain: .automatic(includesZero: false))
      .chartYAxis { AxisMarks(position: .leading) }
      .frame(height: 200)
    }
    .padding(EdgeInsets(top: 16, leading: 18, bottom: 10, trailing: 18))
    .gymPanel()
  }

  private func liftsTable(_ lifts: [WorkoutProgress.LiftRow], today: String) -> some View {
    Grid(alignment: .leading, horizontalSpacing: 14, verticalSpacing: 0) {
      GridRow {
        ForEach(["LIFT", "HEAVIEST NOW", "12 WEEKS", "LAST DONE"], id: \.self) { title in
          Text(title)
            .font(SerenityType.scaledSystem(size: 11, weight: .semibold))
            .tracking(0.7)
            .foregroundStyle(SerenityPalette.textSecondary)
        }
      }
      .padding(.vertical, 8)
      ForEach(lifts, id: \.key) { lift in
        GridRowDivider()
        GridRow {
          Button(lift.name) { liftKey = lift.key }
            .buttonStyle(.plain)
          Text(WorkoutFormat.set(lift.heaviest)).monospacedDigit()
          trend(lift)
          Text(WorkoutFormat.day(lift.lastDay, today: today).capitalizedFirst)
            .frame(maxWidth: .infinity, alignment: .leading)
        }
        .font(SerenityType.scaledSystem(size: 13, weight: .regular))
        .padding(.vertical, 9)
      }
    }
    .padding(.horizontal, 14)
    .frame(maxWidth: .infinity, alignment: .leading)
    .gymPanel()
  }

  @ViewBuilder private func trend(_ lift: WorkoutProgress.LiftRow) -> some View {
    if lift.flatWeeks >= 3 {
      Text("same for \(lift.flatWeeks) weeks").foregroundStyle(SerenityPalette.attention)
    } else if let change = lift.change, change > 0 {
      Text("up \(WorkoutFormat.weight(change)) kg").foregroundStyle(SerenityPalette.routineAccent)
    } else if let change = lift.change, change < 0 {
      Text("down \(WorkoutFormat.weight(-change)) kg").foregroundStyle(SerenityPalette.textSecondary)
    } else {
      Text("—").foregroundStyle(SerenityPalette.textSecondary)
    }
  }

  private func visitsPanel(today: String) -> some View {
    let visits = WorkoutProgress.visits(checks: appState.routineChecks, routineId: routineId, today: today)
    let target: Int? = {
      if case .timesPerWeek(let count) = appState.routine(id: routineId)?.schedule { return count }
      return nil
    }()
    return VStack(alignment: .leading, spacing: 10) {
      HStack(alignment: .firstTextBaseline) {
        Text("Visits a week")
          .font(SerenityType.scaledSystem(size: 14, weight: .semibold))
        Spacer()
        if let target {
          Text("target \(target)")
            .font(SerenityType.scaledSystem(size: 12.5, weight: .regular))
            .foregroundStyle(SerenityPalette.textSecondary)
        }
      }
      Chart {
        ForEach(Array(visits.enumerated()), id: \.offset) { index, week in
          BarMark(x: .value("Week", index), y: .value("Visits", week.count))
            .foregroundStyle(index == visits.count - 1 ? SerenityPalette.routineAccent.opacity(0.35) : SerenityPalette.routineAccent)
            .accessibilityLabel("Week of \(week.weekStart.formatted(.dateTime.day().month()))")
            .accessibilityValue("\(week.count)")
        }
        if let target {
          RuleMark(y: .value("Target", target))
            .lineStyle(StrokeStyle(lineWidth: 1.5, dash: [4, 3]))
            .foregroundStyle(SerenityPalette.textSecondary)
        }
      }
      .chartXAxis(.hidden)
      .chartYAxis(.hidden)
      .frame(height: 72)
      HStack {
        Text(visits.first.map { $0.weekStart.formatted(.dateTime.day().month(.abbreviated)) } ?? "")
        Spacer()
        Text("this week, \(visits.last?.count ?? 0) so far")
      }
      .font(SerenityType.scaledSystem(size: 12.5, weight: .regular))
      .foregroundStyle(SerenityPalette.textSecondary)
    }
    .padding(EdgeInsets(top: 14, leading: 16, bottom: 14, trailing: 16))
    .gymPanel()
  }

  private func recentPanel(_ workouts: [WorkoutEntity], today: String) -> some View {
    VStack(alignment: .leading, spacing: 0) {
      Text("Recent workouts")
        .font(SerenityType.scaledSystem(size: 14, weight: .semibold))
        .padding(EdgeInsets(top: 12, leading: 14, bottom: 8, trailing: 14))
      if workouts.isEmpty {
        Text("None yet.")
          .font(SerenityType.body)
          .foregroundStyle(SerenityPalette.textSecondary)
          .padding(.horizontal, 14)
          .padding(.bottom, 12)
      }
      ForEach(workouts.prefix(6)) { workout in
        Button {
          openWorkout(workout.id)
        } label: {
          HStack(spacing: 8) {
            VStack(alignment: .leading, spacing: 1) {
              Text("\(workout.sessionName ?? "Workout") · \(WorkoutFormat.day(workout.day, today: today))")
                .font(SerenityType.scaledSystem(size: 13, weight: .medium))
                .foregroundStyle(SerenityPalette.textPrimary)
              Text(GymFormat.line(workout))
                .font(SerenityType.scaledSystem(size: 12, weight: .regular))
                .foregroundStyle(SerenityPalette.textSecondary)
                .monospacedDigit()
            }
            Spacer()
            Image(systemName: "pencil")
              .foregroundStyle(SerenityPalette.textSecondary)
          }
          .padding(.horizontal, 12)
          .padding(.vertical, 8)
          .overlay(alignment: .top) { Rectangle().fill(SerenityPalette.thinBorder).frame(height: 1) }
          .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel("Edit \(workout.sessionName ?? "workout"), \(WorkoutFormat.day(workout.day, today: today))")
      }
    }
    .gymPanel()
  }
}
