import SwiftUI
import UniformTypeIdentifiers

/// What is being dragged on the plan, as plain text.
enum GymDrag: Equatable {
  case session(String)
  case exercise(String)
  case library(PickedExercise)

  var provider: NSItemProvider {
    switch self {
    case .session(let id): NSItemProvider(object: "session:\(id)" as NSString)
    case .exercise(let id): NSItemProvider(object: "exercise:\(id)" as NSString)
    case .library(let picked): NSItemProvider(object: "library:\(picked.libraryId ?? ""):\(picked.name)" as NSString)
    }
  }

  init?(_ text: String) {
    let parts = text.split(separator: ":", maxSplits: 2, omittingEmptySubsequences: false).map(String.init)
    switch (parts.first, parts.count) {
    case ("session", 2): self = .session(parts[1])
    case ("exercise", 2): self = .exercise(parts[1])
    case ("library", 3): self = .library(PickedExercise(libraryId: parts[1].isEmpty ? nil : parts[1], name: parts[2]))
    default: return nil
    }
  }
}

private struct GymDrop: DropDelegate {
  @Binding var over: Bool
  let perform: (GymDrag) -> Void

  func dropEntered(info: DropInfo) { over = true }
  func dropExited(info: DropInfo) { over = false }

  func performDrop(info: DropInfo) -> Bool {
    over = false
    guard let provider = info.itemProviders(for: [UTType.text]).first else { return false }
    _ = provider.loadObject(ofClass: NSString.self) { object, _ in
      guard let drag = (object as? String).flatMap(GymDrag.init) else { return }
      DispatchQueue.main.async { perform(drag) }
    }
    return true
  }
}

extension AppState {
  /// Drops something on a session, before `target` or last.
  func dropOnPlan(_ drag: GymDrag, routineId: String, sessionId: String, target: String? = nil) async {
    switch drag {
    case .session(let id): await updatePlan(routineId: routineId) { $0.moveSession(id, to: sessionId) }
    case .exercise(let id): await updatePlan(routineId: routineId) { $0.moveExercise(id, toSession: sessionId, at: target) }
    case .library(let picked): await planExercise(picked, routineId: routineId, sessionId: sessionId, before: target)
    }
  }
}

// MARK: - Session tabs

struct GymSessionTabs: View {
  @EnvironmentObject private var appState: AppState
  let routineId: String
  @Binding var sessionId: String?

  var body: some View {
    let sessions = appState.routine(id: routineId)?.plan?.sessions ?? []
    ScrollView(.horizontal, showsIndicators: false) {
      HStack(spacing: 4) {
        ForEach(sessions) { session in
          GymSessionTab(session: session, selected: session.id == (sessionId ?? sessions.first?.id)) {
            sessionId = session.id
          } drop: { drag in
            Task { await appState.dropOnPlan(drag, routineId: routineId, sessionId: session.id) }
          }
        }
        Button {
          Task {
            let name = appState.routine(id: routineId)?.plan?.nextSessionName ?? "Session 1"
            if let id = await appState.createSession(routineId: routineId, name: name) { sessionId = id }
          }
        } label: {
          Label("Session", systemImage: "plus")
            .font(SerenityType.scaledSystem(size: 13.5, weight: .medium))
            .foregroundStyle(SerenityPalette.accent)
            .padding(.horizontal, 10)
            .frame(height: 32)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .hoverCursor(.pointingHand)
        .accessibilityLabel("New session")
      }
    }
  }
}

private struct GymSessionTab: View {
  let session: WorkoutSession
  let selected: Bool
  let select: () -> Void
  let drop: (GymDrag) -> Void
  @State private var over = false

  var body: some View {
    let shape = RoundedRectangle(cornerRadius: 10, style: .continuous)
    HStack(spacing: 7) {
      Text(session.name)
        .fontWeight(.semibold)
        .foregroundStyle(selected ? SerenityPalette.textPrimary : SerenityPalette.textSecondary)
      Text("\(session.exercises.count)")
        .foregroundStyle(SerenityPalette.textSecondary)
        .monospacedDigit()
    }
    .font(SerenityType.scaledSystem(size: 14, weight: .regular))
    .lineLimit(1)
    .padding(.horizontal, 12)
    .frame(height: 32)
    .background(selected ? SerenityPalette.activeItemBackground : .clear, in: shape)
    .overlay(shape.strokeBorder(over ? SerenityPalette.accent : selected ? SerenityPalette.border : .clear, lineWidth: 1))
    .contentShape(shape)
    .onTapGesture(perform: select)
    .hoverCursor(.pointingHand)
    .onDrag { GymDrag.session(session.id).provider }
    .onDrop(of: [UTType.text], delegate: GymDrop(over: $over, perform: drop))
    .accessibilityElement(children: .ignore)
    .accessibilityLabel("\(session.name), \(session.exercises.count == 1 ? "1 exercise" : "\(session.exercises.count) exercises")")
    .accessibilityAddTraits(selected ? [.isButton, .isSelected] : .isButton)
    .accessibilityAction(.default, select)
  }
}

// MARK: - Workbench

/// The plan: one session on the left; the movement on show and the exercise library on the right.
struct GymWorkbench: View {
  @EnvironmentObject private var appState: AppState
  let routineId: String
  @Binding var sessionId: String?

  /// What the stage shows; nil follows the session's first exercise.
  @State private var look: PickedExercise?
  @State private var swapping: PlannedExercise?
  @State private var query = ""
  @State private var scope: ExerciseCatalogue.Scope = .fits
  @State private var gear: ExerciseGear?
  /// In the session when it was opened. They go last in the library; ones added since stay where they are.
  @State private var settled: Set<WorkoutExerciseKey> = []

  var body: some View {
    let plan = appState.routine(id: routineId)?.plan ?? WorkoutPlan()
    let session = plan.session(id: sessionId) ?? plan.sessions.first
    let catalogue = ExerciseCatalogue(workouts: appState.workouts, plans: appState.routines.compactMap(\.plan))
    let shown = look ?? session?.exercises.first.map { PickedExercise(libraryId: $0.libraryId, name: $0.name) } ?? catalogue.entries.first?.picked
    let planned = shown.flatMap { picked in session?.exercises.first { $0.isSameExercise(libraryId: picked.libraryId, name: picked.name) } }
    GeometryReader { proxy in
      let left = proxy.size.width > 1050 ? 350 : max(236, min(300, proxy.size.width * 0.37))
      let right = proxy.size.width - left - 12
      HStack(alignment: .top, spacing: 12) {
        sessionPane(session, plan: plan, shown: shown, planned: planned)
          .frame(width: left)
        VStack(spacing: 10) {
          if let shown {
            GymStage(
              picked: shown,
              planned: planned,
              entry: catalogue.entry(shown),
              sessionName: session?.name,
              swapping: swapping?.name,
              width: right,
              limit: proxy.size.height * 0.44,
              change: { change in edit(planned, in: session, change) },
              add: { add(shown, to: session) },
              swap: { startSwap(planned, in: session, catalogue: catalogue) },
              cancelSwap: { swapping = nil },
              remove: { remove(planned, from: session) }
            )
          }
          GymLibrary(
            catalogue: catalogue,
            session: session,
            shown: shown,
            swapping: swapping != nil,
            settled: settled,
            width: right,
            query: $query,
            scope: $scope,
            gear: $gear,
            look: { look = $0 },
            add: { add($0, to: session) }
          )
        }
        .frame(width: right)
      }
      .frame(height: proxy.size.height)
    }
    .onAppear { settled = Set(session?.exercises.map(\.key) ?? []) }
    .onChange(of: session?.id) { _, _ in
      settled = Set(session?.exercises.map(\.key) ?? [])
      look = nil
      swapping = nil
      query = ""
      scope = .fits
    }
  }

  // MARK: Session

  private func sessionPane(_ session: WorkoutSession?, plan: WorkoutPlan, shown: PickedExercise?, planned: PlannedExercise?) -> some View {
    VStack(alignment: .leading, spacing: 0) {
      if let session {
        GymSessionHeader(routineId: routineId, session: session) { sessionId = $0 }
          .id(session.id)
        SerenityThemedScrollView {
          VStack(spacing: 0) {
            ForEach(session.exercises) { exercise in
              GymPlanRow(exercise: exercise, lastWeight: lastWeight(exercise), selected: planned?.id == exercise.id) {
                look = PickedExercise(libraryId: exercise.libraryId, name: exercise.name)
                swapping = nil
              } change: { change in
                edit(exercise, in: session, change)
              } remove: {
                remove(exercise, from: session)
              } drop: { drag in
                Task { await appState.dropOnPlan(drag, routineId: routineId, sessionId: session.id, target: exercise.id) }
              }
            }
            GymDropSpace(empty: session.exercises.isEmpty) { drag in
              Task { await appState.dropOnPlan(drag, routineId: routineId, sessionId: session.id) }
            }
          }
          .padding(.horizontal, 5)
        }
        if plan.sessions.contains(where: { !$0.exercises.isEmpty }) {
          PlannedBalance(plan: plan, adding: planned == nil ? shown?.libraryId : nil)
        }
      } else {
        starters
      }
    }
    .frame(maxHeight: .infinity, alignment: .top)
    .gymPanel()
  }

  private var starters: some View {
    VStack(alignment: .leading, spacing: 8) {
      Text("Start from")
        .font(SerenityType.scaledSystem(size: 15, weight: .semibold))
      ForEach(WorkoutStarter.allCases) { starter in
        WorkoutStarterCard(starter: starter, selected: false) {
          Task { await appState.updatePlan(routineId: routineId) { $0.sessions = starter.sessions() } }
        }
      }
    }
    .padding(12)
  }

  private func lastWeight(_ exercise: PlannedExercise) -> Double? {
    WorkoutLogic.lastTime(of: WorkoutExerciseKey(libraryId: exercise.libraryId, name: exercise.name), before: "9999-12-31", in: appState.workouts)?.sets.map(\.weight).max()
  }

  // MARK: Changes

  private func edit(_ exercise: PlannedExercise?, in session: WorkoutSession?, _ change: @escaping (inout PlannedExercise) -> Void) {
    guard let exercise, let session else { return }
    Task {
      await appState.updateSession(routineId: routineId, sessionId: session.id) { session in
        guard let index = session.exercises.firstIndex(where: { $0.id == exercise.id }) else { return }
        change(&session.exercises[index])
      }
    }
  }

  private func add(_ picked: PickedExercise, to session: WorkoutSession?) {
    look = picked
    let old = swapping
    // One already in the session can't stand in for another; keep choosing.
    if old != nil, session?.exercises.contains(where: { $0.isSameExercise(libraryId: picked.libraryId, name: picked.name) }) == true { return }
    swapping = nil
    Task {
      var target = session?.id
      if target == nil { target = await appState.createSession(routineId: routineId, name: "Session 1") }
      guard let target else { return }
      if let old {
        await appState.swapPlannedExercise(old.id, for: picked, routineId: routineId, sessionId: target)
      } else {
        await appState.planExercise(picked, routineId: routineId, sessionId: target)
      }
    }
  }

  private func startSwap(_ exercise: PlannedExercise?, in session: WorkoutSession?, catalogue: ExerciseCatalogue) {
    guard let exercise else { return }
    let taken = Set(session?.exercises.map(\.key) ?? [])
    let muscles = ExerciseLibrary.shared.exercise(id: exercise.libraryId)?.muscles ?? []
    query = ""
    gear = nil
    scope = MuscleGroup.allCases.first { !$0.muscles.isDisjoint(with: muscles) }.map { .group($0) } ?? .all
    swapping = exercise
    look = catalogue.results(scope: .fits, areas: ExerciseCatalogue.areas(of: [exercise])).first { !taken.contains($0.key) }?.picked ?? look
  }

  private func remove(_ exercise: PlannedExercise?, from session: WorkoutSession?) {
    guard let exercise, let session else { return }
    look = PickedExercise(libraryId: exercise.libraryId, name: exercise.name)
    swapping = nil
    Task { await appState.removePlannedExercise(exercise.id, routineId: routineId, sessionId: session.id) }
  }
}

/// The session's name, typed in place, and its menu.
private struct GymSessionHeader: View {
  @EnvironmentObject private var appState: AppState
  let routineId: String
  let session: WorkoutSession
  let select: (String?) -> Void

  @State private var name = ""
  @State private var confirmDelete = false
  @FocusState private var focused: Bool

  var body: some View {
    HStack(spacing: 6) {
      VStack(alignment: .leading, spacing: 1) {
        TextField("Session name", text: $name)
          .textFieldStyle(.plain)
          .font(SerenityType.scaledSystem(size: 17, weight: .semibold))
          .focused($focused)
          .onSubmit { focused = false }
        Text(lastLine)
          .font(SerenityType.scaledSystem(size: 12.5, weight: .regular))
          .foregroundStyle(SerenityPalette.textSecondary)
      }
      Menu {
        Button("Rename") { focused = true }
        Button("Duplicate") { Task { await appState.duplicateSession(routineId: routineId, sessionId: session.id) } }
        Divider()
        Button("Delete", role: .destructive) { confirmDelete = true }
      } label: {
        Image(systemName: "ellipsis")
          .foregroundStyle(SerenityPalette.textSecondary)
          .frame(width: 26, height: 26)
          .contentShape(Rectangle())
      }
      .menuStyle(.borderlessButton)
      .menuIndicator(.hidden)
      .fixedSize()
      .accessibilityLabel("More for \(session.name)")
    }
    .padding(EdgeInsets(top: 10, leading: 14, bottom: 6, trailing: 8))
    .onAppear { name = session.name }
    .onChange(of: session.name) { _, new in if !focused { name = new } }
    .onChange(of: focused) { _, focused in if !focused { save() } }
    .onDisappear(perform: save)
    .confirmationDialog("Delete \(session.name)?", isPresented: $confirmDelete) {
      Button("Delete session", role: .destructive) {
        select(nil)
        Task { await appState.deleteSession(routineId: routineId, sessionId: session.id) }
      }
    } message: {
      Text("Past workouts stay in History.")
    }
  }

  private func save() {
    guard name != session.name else { return }
    if name.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
      name = session.name
    } else {
      let name = name
      Task { await appState.renameSession(routineId: routineId, sessionId: session.id, name: name) }
    }
  }

  private var lastLine: String {
    let sets = session.exercises.reduce(0) { $0 + $1.sets }, count = sets == 1 ? "1 set" : "\(sets) sets"
    guard let last = WorkoutLogic.lastDoneDay(sessionId: session.id, routineId: routineId, in: appState.workouts) else { return session.exercises.isEmpty ? "No exercises yet" : "\(count) · not done yet" }
    let today = appState.workoutDayKey(), label = WorkoutFormat.day(last, today: today)
    return last == today ? "\(count) · done today" : label == "yesterday" ? "\(count) · done yesterday" : "\(count) · last \(label)"
  }
}

/// − value + in one short line.
struct GymStepper: View {
  let label: String
  let value: String
  var showsButtons = true
  let change: (Int) -> Void

  var body: some View {
    HStack(spacing: 1) {
      if showsButtons { button("minus", "Less", -1) }
      Text(value)
        .fontWeight(.semibold)
        .monospacedDigit()
      if showsButtons { button("plus", "More", 1) }
    }
    .fixedSize()
  }

  private func button(_ symbol: String, _ word: String, _ delta: Int) -> some View {
    Button { change(delta) } label: {
      Image(systemName: symbol)
        .font(SerenityType.scaledSystem(size: 11, weight: .semibold))
        .foregroundStyle(SerenityPalette.textSecondary)
        .frame(width: 20, height: 22)
        .contentShape(Rectangle())
    }
    .buttonStyle(.plain)
    .hoverCursor(.pointingHand)
    .accessibilityLabel("\(word) \(label)")
  }
}

extension PlannedExercise {
  var key: WorkoutExerciseKey { WorkoutExerciseKey(libraryId: libraryId, name: name) }
  mutating func stepSets(_ delta: Int) { sets = max(1, min(12, sets + delta)) }
  mutating func stepReps(_ delta: Int) { reps = max(1, min(60, reps + delta)) }
  mutating func stepWeight(_ delta: Int) { weightStep = max(0.5, min(20, weightStep + Double(delta) * 0.5)) }
}

private struct GymPlanRow: View {
  let exercise: PlannedExercise
  let lastWeight: Double?
  let selected: Bool
  let select: () -> Void
  let change: (@escaping (inout PlannedExercise) -> Void) -> Void
  let remove: () -> Void
  let drop: (GymDrag) -> Void

  @State private var hovering = false
  @State private var over = false

  var body: some View {
    let active = hovering || selected
    HStack(spacing: 10) {
      ExerciseDrawingView(libraryId: exercise.libraryId, size: 52, height: 40, cornerRadius: 8, stillAspect: 1.3)
        .frame(width: 52)
      VStack(alignment: .leading, spacing: 0) {
        Text(exercise.name)
          .font(SerenityType.scaledSystem(size: 14.5, weight: .medium))
          .lineLimit(1)
        HStack(spacing: 4) {
          GymStepper(label: "sets of \(exercise.name)", value: "\(exercise.sets)", showsButtons: active) { delta in change { $0.stepSets(delta) } }
          Text("×").foregroundStyle(SerenityPalette.textSecondary)
          GymStepper(label: "reps of \(exercise.name)", value: "\(exercise.reps)", showsButtons: active) { delta in change { $0.stepReps(delta) } }
          // The buttons take the note's room, so it shortens and then goes.
          ViewThatFits(in: .horizontal) {
            Text(note)
            Text(note.replacingOccurrences(of: " last", with: ""))
            Color.clear.frame(width: 0)
          }
          .font(SerenityType.scaledSystem(size: 12.5, weight: .regular))
          .foregroundStyle(SerenityPalette.textSecondary)
          .lineLimit(1)
          .padding(.leading, 4)
        }
        .font(SerenityType.scaledSystem(size: 13.5, weight: .regular))
        .frame(height: 22)
      }
      .frame(maxWidth: .infinity, alignment: .leading)
      if active {
        Button(action: remove) {
          Image(systemName: "xmark")
            .font(SerenityType.scaledSystem(size: 11, weight: .semibold))
            .foregroundStyle(SerenityPalette.textSecondary)
            .frame(width: 22, height: 26)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .hoverCursor(.pointingHand)
        .help("Remove")
        .accessibilityLabel("Remove \(exercise.name)")
      }
    }
    .padding(.horizontal, 8)
    .frame(height: 52)
    .background(selected ? SerenityPalette.activeItemBackground : hovering ? SerenityPalette.panelBackgroundRaised : .clear, in: RoundedRectangle(cornerRadius: 10, style: .continuous))
    .overlay(alignment: .top) { if over { Rectangle().fill(SerenityPalette.accent).frame(height: 2) } }
    .contentShape(Rectangle())
    .onTapGesture(perform: select)
    .onHover { hovering = $0 }
    .onDrag { GymDrag.exercise(exercise.id).provider }
    .onDrop(of: [UTType.text], delegate: GymDrop(over: $over, perform: drop))
    .accessibilityElement(children: .contain)
    .accessibilityLabel(exercise.name)
    .accessibilityAddTraits(selected ? .isSelected : [])
    .accessibilityAction(named: "Show") { select() }
  }

  private var note: String {
    if let lastWeight, lastWeight > 0 { return "\(WorkoutFormat.weight(lastWeight)) kg last" }
    return exercise.libraryId == nil ? "yours" : lastWeight == nil ? "new to you" : ""
  }
}

/// The rest of the list takes a drop too, and says so while the session is empty.
private struct GymDropSpace: View {
  let empty: Bool
  let drop: (GymDrag) -> Void
  @State private var over = false

  var body: some View {
    Text(empty ? "Nothing here yet. Press + on an exercise, or drag one in." : "")
      .font(SerenityType.scaledSystem(size: 14, weight: .regular))
      .foregroundStyle(SerenityPalette.textSecondary)
      .multilineTextAlignment(.center)
      .padding(.horizontal, 16)
      .frame(maxWidth: .infinity, minHeight: empty ? 120 : 56)
      .contentShape(Rectangle())
      .overlay(alignment: .top) { if over { Rectangle().fill(SerenityPalette.accent).frame(height: 2) } }
      .onDrop(of: [UTType.text], delegate: GymDrop(over: $over, perform: drop))
  }
}

/// Planned sets per muscle over every session, with what the exercise on show would add.
struct PlannedBalance: View {
  let plan: WorkoutPlan
  /// A library exercise not in the session yet.
  var adding: String?

  private static let main = ["Chest", "Lats", "Front Delts", "Quads", "Hamstrings", "Glutes", "Core", "Biceps", "Triceps", "Calves", "Lower Back"]

  var body: some View {
    let week = MuscleWeek(plan: plan)
    let extra = adding.map { MuscleWeek.shares(libraryId: $0).mapValues { $0 * 3 } } ?? [:]
    let heaviest = max(week.sets.values.max() ?? 1, 0.1)
    let names = extra.sorted { ($0.value, $1.key) > ($1.value, $0.key) }.map(\.key)
    let rows = (names + week.rows.map(\.muscle).filter { extra[$0] == nil }).prefix(5)
    let top = max(heaviest, rows.map { (week.sets[$0] ?? 0) + (extra[$0] ?? 0) }.max() ?? 0)
    let missing = Self.main.filter { week.sets[$0] == nil }
    HStack(alignment: .center, spacing: 12) {
      MuscleMapView(highlight: MuscleHighlight(), levels: levels(week, heaviest))
        .frame(width: 108)
      VStack(alignment: .leading, spacing: 2) {
        Text("All sessions, \(week.total == 1 ? "1 set" : "\(week.total) sets")")
          .font(SerenityType.scaledSystem(size: 13.5, weight: .semibold))
          .lineLimit(1)
          .minimumScaleFactor(0.8)
          .padding(.bottom, 1)
        ForEach(rows, id: \.self) { muscle in
          let sets = week.sets[muscle] ?? 0
          HStack(spacing: 6) {
            Text(muscle)
              .lineLimit(1)
              .minimumScaleFactor(0.8)
              .frame(width: 72, alignment: .leading)
            GeometryReader { proxy in
              HStack(spacing: 0) {
                Rectangle().fill(MuscleColors.primary).frame(width: proxy.size.width * sets / top)
                Rectangle().fill(SerenityPalette.accent).frame(width: proxy.size.width * (extra[muscle] ?? 0) / top)
              }
              .frame(maxWidth: .infinity, alignment: .leading)
              .background(SerenityPalette.thinBorder)
              .clipShape(Capsule())
            }
            .frame(height: 5)
            Text(sets.formatted(.number.precision(.fractionLength(0...1))))
              .fontWeight(.semibold)
              .monospacedDigit()
              .frame(width: 26, alignment: .trailing)
          }
          .font(SerenityType.scaledSystem(size: 12.5, weight: .regular))
          .frame(height: 16)
          .accessibilityElement(children: .combine)
        }
        Text(missing.isEmpty ? "Every main muscle is covered" : "None yet: \(missing.prefix(3).joined(separator: ", ").lowercased())")
          .font(SerenityType.scaledSystem(size: 12.5, weight: .regular))
          .foregroundStyle(SerenityPalette.textSecondary)
          .lineLimit(1)
          .minimumScaleFactor(0.85)
      }
    }
    .padding(12)
    .frame(maxWidth: .infinity, alignment: .leading)
    .overlay(alignment: .top) { Rectangle().fill(SerenityPalette.thinBorder).frame(height: 1) }
    .help("Supporting muscles count for part of a set. Blue is what the exercise on show would add with 3 sets.")
  }

  private func levels(_ week: MuscleWeek, _ heaviest: Double) -> [String: Double] {
    var levels: [String: Double] = [:]
    for (muscle, sets) in week.sets {
      for region in MuscleWeek.outline(of: muscle) { levels[region] = max(levels[region] ?? 0, pow(sets / heaviest, 1.5)) }
    }
    return levels
  }
}

// MARK: - Stage

/// The movement on show, large, with what you can do with it beside it.
private struct GymStage: View {
  @EnvironmentObject private var appState: AppState
  let picked: PickedExercise
  let planned: PlannedExercise?
  let entry: ExerciseCatalogue.Entry?
  let sessionName: String?
  let swapping: String?
  let width: CGFloat
  let limit: CGFloat
  let change: (@escaping (inout PlannedExercise) -> Void) -> Void
  let add: () -> Void
  let swap: () -> Void
  let cancelSwap: () -> Void
  let remove: () -> Void

  @State private var mistake: MovementMistake?
  @State private var showsSteps = false

  var body: some View {
    let movement = MovementLibrary.shared.entry(libraryId: picked.libraryId)
    let stacked = width < 430
    let height = stacked ? min(width * 0.55, limit) : max(214, min(width * 0.43, limit, 380))
    let layout = stacked ? AnyLayout(VStackLayout(spacing: 0)) : AnyLayout(HStackLayout(spacing: 0))
    layout {
      Group {
        if let movement {
          MovementView(clip: movement.id, kg: entry?.lastWeight, mistake: mistake)
            .overlay(alignment: .bottom) { if let mistake { MovementMistakeLabel(mistake: mistake) } }
            .overlay(alignment: .topLeading) { mistakes(movement) }
        } else {
          ExerciseDrawingView(libraryId: picked.libraryId, size: height, height: height, animated: true, cornerRadius: 0)
        }
      }
      .frame(width: stacked ? width : min(height / 0.75, width * 0.57), height: height)
      .clipped()
      info(movement)
        .padding(12)
        .frame(maxWidth: .infinity, maxHeight: stacked ? 168 : .infinity, alignment: .topLeading)
    }
    .frame(height: stacked ? height + 168 : height)
    .clipShape(RoundedRectangle(cornerRadius: 14, style: .continuous))
    .gymPanel()
    .onChange(of: picked) { _, _ in mistake = nil }
  }

  @ViewBuilder private func mistakes(_ movement: MovementEntry) -> some View {
    let ghosts = movement.mistakes.filter(\.hasGhost)
    if !ghosts.isEmpty {
      Menu {
        Button("Right form only") { mistake = nil }
        Divider()
        ForEach(ghosts) { ghost in Button(ghost.label) { mistake = ghost } }
      } label: {
        Text("Mistakes")
          .font(SerenityType.scaledSystem(size: 12.5, weight: .medium))
      }
      .menuStyle(.borderlessButton)
      .fixedSize()
      .padding(.horizontal, 9)
      .padding(.vertical, 5)
      .background(SerenityPalette.panelBackground.opacity(0.8), in: RoundedRectangle(cornerRadius: 9, style: .continuous))
      .padding(9)
      .accessibilityHint("Shows a common mistake as a faint outline behind the right form")
    }
  }

  @ViewBuilder private func info(_ movement: MovementEntry?) -> some View {
    let exercise = ExerciseLibrary.shared.exercise(id: picked.libraryId)
    VStack(alignment: .leading, spacing: 5) {
      Text(picked.name)
        .font(SerenityType.scaledSystem(size: 17, weight: .semibold))
        .lineLimit(2)
        .fixedSize(horizontal: false, vertical: true)
      Group {
        if let exercise { exerciseMusclesText(exercise) } else { Text("Yours · no picture") }
      }
      .font(SerenityType.scaledSystem(size: 13, weight: .regular))
      .foregroundStyle(SerenityPalette.textSecondary)
      .lineLimit(2)
      Text(loadLine(movement))
        .font(SerenityType.scaledSystem(size: 12.5, weight: .regular))
        .foregroundStyle(SerenityPalette.textSecondary)
        .monospacedDigit()
        .lineLimit(2)
      Spacer(minLength: 0)
      if let planned, swapping == nil {
        HStack(spacing: 10) {
          labelled("sets") { GymStepper(label: "sets", value: "\(planned.sets)") { delta in change { $0.stepSets(delta) } } }
          labelled("reps") { GymStepper(label: "reps", value: "\(planned.reps)") { delta in change { $0.stepReps(delta) } } }
        }
        HStack(spacing: 6) {
          Text("Weight step").foregroundStyle(SerenityPalette.textSecondary)
          GymStepper(label: "weight step", value: "\(WorkoutFormat.weight(planned.weightStep)) kg") { delta in change { $0.stepWeight(delta) } }
        }
        .font(SerenityType.scaledSystem(size: 13, weight: .regular))
        HStack(spacing: 6) {
          Button("Swap", action: swap).buttonStyle(GymQuietButtonStyle())
          Button("Remove", action: remove).buttonStyle(GymQuietButtonStyle())
          steps(exercise)
        }
      } else {
        Button(action: add) {
          Text(planned != nil ? "Already in \(sessionName ?? "this session")" : swapping.map { "Swap in for \($0)" } ?? "Add to \(sessionName ?? "Session 1")")
            .multilineTextAlignment(.leading)
            .lineLimit(2)
        }
        .buttonStyle(GymQuietButtonStyle(tint: planned == nil ? SerenityPalette.accent : SerenityPalette.textSecondary))
        .disabled(planned != nil)
        HStack(spacing: 6) {
          if swapping != nil { Button("Cancel swap", action: cancelSwap).buttonStyle(GymQuietButtonStyle()) }
          steps(exercise)
        }
      }
    }
  }

  private func labelled(_ word: String, @ViewBuilder stepper: () -> some View) -> some View {
    HStack(spacing: 4) {
      stepper()
      Text(word).foregroundStyle(SerenityPalette.textSecondary)
    }
    .font(SerenityType.scaledSystem(size: 14, weight: .regular))
  }

  /// "82.5 kg last: 20 kg bar, 20, 10 and 1.25 on each side".
  private func loadLine(_ movement: MovementEntry?) -> String {
    guard let entry else { return "new to you" }
    guard let kg = entry.lastWeight, kg > 0, let movement,
          let plates = MovementLibrary.shared.mount(clip: movement.id).flatMap({ MovementPlates.caption($0, kg: kg) }) else { return entry.history }
    return "\(entry.history): \(plates)"
  }

  @ViewBuilder private func steps(_ exercise: LibraryExercise?) -> some View {
    if let exercise {
      Button("How to") { showsSteps = true }
        .buttonStyle(GymQuietButtonStyle())
        .popover(isPresented: $showsSteps, arrowEdge: .bottom) { howTo(exercise) }
    }
  }

  private func howTo(_ exercise: LibraryExercise) -> some View {
    ScrollView {
      VStack(alignment: .leading, spacing: 8) {
        Text(exercise.name)
          .font(SerenityType.scaledSystem(size: 16, weight: .semibold))
        ForEach(Array(exercise.steps.enumerated()), id: \.offset) { index, step in
          HStack(alignment: .firstTextBaseline, spacing: 6) {
            Text("\(index + 1).").foregroundStyle(SerenityPalette.textSecondary).monospacedDigit()
            Text(step).fixedSize(horizontal: false, vertical: true)
          }
        }
        if exercise.steps.isEmpty {
          Text("No written steps for this one.").foregroundStyle(SerenityPalette.textSecondary)
        }
        if let spoken = MovementLibrary.shared.entry(libraryId: exercise.id)?.mistakes.map(\.label), !spoken.isEmpty {
          Text("Avoid: " + spoken.map { $0.prefix(1).lowercased() + $0.dropFirst() }.joined(separator: "; ") + ".")
            .foregroundStyle(SerenityPalette.textSecondary)
        }
        ForEach(exercise.credits, id: \.self) { line in
          Text(line)
            .font(SerenityType.scaledSystem(size: 11.5, weight: .regular))
            .foregroundStyle(SerenityPalette.textSecondary)
        }
      }
      .font(SerenityType.scaledSystem(size: 14, weight: .regular))
      .padding(16)
      .frame(maxWidth: .infinity, alignment: .leading)
    }
    .frame(width: 340)
    .frame(maxHeight: 420)
  }
}

/// A small tinted button; the page has no large filled ones.
struct GymQuietButtonStyle: ButtonStyle {
  var tint: Color?

  func makeBody(configuration: Configuration) -> some View {
    let shape = RoundedRectangle(cornerRadius: 9, style: .continuous)
    configuration.label
      .font(SerenityType.scaledSystem(size: 13.5, weight: .semibold))
      .foregroundStyle(tint ?? SerenityPalette.textPrimary)
      .padding(.horizontal, 9)
      .padding(.vertical, 6)
      .background(tint.map { $0.opacity(0.16) } ?? SerenityPalette.panelBackgroundRaised, in: shape)
      .overlay(shape.stroke(tint == nil ? SerenityPalette.thinBorder : .clear, lineWidth: 1))
      .contentShape(shape)
      .opacity(configuration.isPressed ? 0.7 : 1)
      .hoverCursor(.pointingHand)
  }
}

// MARK: - Library

private struct GymLibrary: View {
  let catalogue: ExerciseCatalogue
  let session: WorkoutSession?
  let shown: PickedExercise?
  let swapping: Bool
  let settled: Set<WorkoutExerciseKey>
  let width: CGFloat
  @Binding var query: String
  @Binding var scope: ExerciseCatalogue.Scope
  @Binding var gear: ExerciseGear?
  let look: (PickedExercise) -> Void
  let add: (PickedExercise) -> Void

  @FocusState private var gridFocused: Bool

  private static let gap: CGFloat = 8
  /// Keeps the scrollbar off the + buttons.
  private static let gutter: CGFloat = 16

  var body: some View {
    let exercises = session?.exercises ?? []
    let found = catalogue.results(query, scope: scope, gear: gear, areas: ExerciseCatalogue.areas(of: exercises))
    let results = query.isEmpty && scope != .yours ? found.filter { !settled.contains($0.key) } + found.filter { settled.contains($0.key) } : found
    let columns = max(2, Int((width - Self.gutter + Self.gap) / (112 + Self.gap)))
    VStack(alignment: .leading, spacing: 8) {
      ViewThatFits(in: .horizontal) {
        HStack(spacing: 4) {
          search(results)
          gearChips
        }
        HStack(spacing: 8) {
          search(results)
          gearMenu
        }
      }
      ScrollView(.horizontal, showsIndicators: false) {
        HStack(spacing: 4) {
          if !exercises.isEmpty { chip("Fits \(session?.name ?? "")", .fits) }
          chip("All", .all)
          chip("Yours", .yours)
          ForEach(MuscleGroup.allCases) { chip($0.rawValue, .group($0)) }
        }
      }
      grid(results, columns: columns, exercises: exercises)
    }
  }

  // MARK: Filters

  private func search(_ results: [ExerciseCatalogue.Entry]) -> some View {
    HStack(spacing: 6) {
      Image(systemName: "magnifyingglass")
        .font(SerenityType.scaledSystem(size: 12, weight: .medium))
        .foregroundStyle(SerenityPalette.textSecondary)
      TextField("Search", text: $query)
        .textFieldStyle(.plain)
        .font(SerenityType.scaledSystem(size: 14, weight: .regular))
        .onSubmit { if let first = results.first { add(first.picked) } }
        .onKeyPress(.downArrow) {
          if let first = results.first { look(first.picked) }
          gridFocused = true
          return .handled
        }
      if !query.isEmpty {
        Button { query = "" } label: { Image(systemName: "xmark.circle.fill").foregroundStyle(SerenityPalette.textSecondary) }
          .buttonStyle(.plain)
          .accessibilityLabel("Clear search")
      }
    }
    .padding(.horizontal, 9)
    .frame(minWidth: 104, maxWidth: 220)
    .frame(height: 30)
    .background(SerenityPalette.inputBackground, in: RoundedRectangle(cornerRadius: 9, style: .continuous))
    .overlay(RoundedRectangle(cornerRadius: 9, style: .continuous).stroke(SerenityPalette.thinBorder, lineWidth: 1))
    .help("Search by name, muscle or gear. Return adds the first match.")
  }

  private var gearChips: some View {
    HStack(spacing: 0) {
      Button("Any gear") { gear = nil }.buttonStyle(GymChipStyle(selected: gear == nil))
      ForEach(ExerciseGear.allCases) { item in
        Button(item.rawValue) { gear = item }.buttonStyle(GymChipStyle(selected: gear == item))
      }
    }
    .fixedSize()
  }

  private var gearMenu: some View {
    Picker("Gear", selection: $gear) {
      Text("Any gear").tag(ExerciseGear?.none)
      ForEach(ExerciseGear.allCases) { Text($0.rawValue).tag(Optional($0)) }
    }
    .labelsHidden()
    .fixedSize()
  }

  private func chip(_ title: String, _ value: ExerciseCatalogue.Scope) -> some View {
    let effective: ExerciseCatalogue.Scope = scope == .fits && (session?.exercises.isEmpty ?? true) ? .all : scope
    let selected = query.isEmpty && effective == value
    return Button(title) {
      query = ""
      scope = value
    }
    .buttonStyle(GymChipStyle(selected: selected))
    .accessibilityAddTraits(selected ? .isSelected : [])
  }

  // MARK: Tiles

  private func grid(_ results: [ExerciseCatalogue.Entry], columns: Int, exercises: [PlannedExercise]) -> some View {
    let tile = (width - Self.gutter - CGFloat(columns - 1) * Self.gap) / CGFloat(columns)
    return ScrollViewReader { scroller in
      SerenityThemedScrollView {
        LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: Self.gap), count: columns), spacing: Self.gap) {
          ForEach(results) { entry in
            GymTile(
              entry: entry,
              width: tile,
              selected: shown == entry.picked,
              added: exercises.contains { $0.isSameExercise(libraryId: entry.libraryId, name: entry.name) },
              swapping: swapping
            ) {
              look(entry.picked)
              gridFocused = true
            } add: {
              add(entry.picked)
            }
          }
          if let own = catalogue.ownName(query) {
            Button { add(PickedExercise(libraryId: nil, name: own)); query = "" } label: {
              VStack(spacing: 6) {
                Image(systemName: "plus").font(SerenityType.scaledSystem(size: 17, weight: .regular))
                Text("Add “\(own)” as your own")
                  .font(SerenityType.scaledSystem(size: 13, weight: .medium))
                  .multilineTextAlignment(.center)
                  .lineLimit(3)
              }
              .foregroundStyle(SerenityPalette.accent)
              .padding(8)
              .frame(maxWidth: .infinity, minHeight: tile * 0.75 + 46)
              .overlay(RoundedRectangle(cornerRadius: 11, style: .continuous).strokeBorder(SerenityPalette.border, style: StrokeStyle(lineWidth: 1.5, dash: [5, 4])))
              .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .hoverCursor(.pointingHand)
          }
        }
        .padding(.vertical, 2)
        .padding(.trailing, Self.gutter)
        if results.isEmpty, query.isEmpty {
          Text(scope == .yours ? "Exercises you do, plan or name show up here." : "Nothing here with that gear.")
            .font(SerenityType.body)
            .foregroundStyle(SerenityPalette.textSecondary)
            .padding(20)
        }
      }
      .focusable()
      .focused($gridFocused)
      .focusEffectDisabled()
      .onKeyPress(keys: [.leftArrow, .rightArrow, .upArrow, .downArrow]) { press in
        let step = [.leftArrow: -1, .rightArrow: 1, .upArrow: -columns, .downArrow: columns][press.key] ?? 0
        let next = (results.firstIndex { $0.picked == shown } ?? -step) + step
        guard results.indices.contains(next) else { return .ignored }
        look(results[next].picked)
        scroller.scrollTo(results[next].id)
        return .handled
      }
      .onKeyPress(.return) {
        guard let shown else { return .ignored }
        add(shown)
        return .handled
      }
      .onChange(of: scope) { _, _ in if let first = results.first { scroller.scrollTo(first.id, anchor: .top) } }
    }
  }
}

private struct GymChipStyle: ButtonStyle {
  let selected: Bool

  func makeBody(configuration: Configuration) -> some View {
    configuration.label
      .font(SerenityType.scaledSystem(size: 13, weight: .medium))
      .lineLimit(1)
      .padding(.horizontal, 8)
      .frame(height: 26)
      .foregroundStyle(selected ? SerenityPalette.windowBackground : SerenityPalette.textSecondary)
      .background(selected ? SerenityPalette.textPrimary : .clear, in: RoundedRectangle(cornerRadius: 8, style: .continuous))
      .contentShape(Rectangle())
      .opacity(configuration.isPressed ? 0.7 : 1)
      .hoverCursor(.pointingHand)
  }
}

private struct GymTile: View {
  let entry: ExerciseCatalogue.Entry
  let width: CGFloat
  let selected: Bool
  let added: Bool
  let swapping: Bool
  let look: () -> Void
  let add: () -> Void

  @State private var hovering = false
  @State private var playing = false

  var body: some View {
    let exercise = ExerciseLibrary.shared.exercise(id: entry.libraryId)
    let shape = RoundedRectangle(cornerRadius: 11, style: .continuous)
    VStack(alignment: .leading, spacing: 0) {
      // Under 120 points the drawing stays a still, so only the tile under the pointer runs.
      ExerciseDrawingView(libraryId: entry.libraryId, size: min(width, 119), height: min(width * 0.75, 119), cornerRadius: 0, stillAspect: 4 / 3)
        .frame(height: width * 0.75)
        .overlay { if playing, let movement = MovementLibrary.shared.entry(libraryId: entry.libraryId) { MovementView(clip: movement.id).allowsHitTesting(false) } }
        .clipped()
      VStack(alignment: .leading, spacing: 1) {
        Text(entry.name)
          .font(SerenityType.scaledSystem(size: 13, weight: .medium))
          .lineLimit(2)
          .fixedSize(horizontal: false, vertical: true)
        Text([exercise.map { ExerciseGear($0).rawValue } ?? "Yours", weight].compactMap { $0 }.joined(separator: " · "))
          .font(SerenityType.scaledSystem(size: 12, weight: .regular))
          .foregroundStyle(SerenityPalette.textSecondary)
          .lineLimit(1)
      }
      .padding(.horizontal, 8)
      .padding(.top, 6)
      .frame(maxWidth: .infinity, minHeight: 52, alignment: .topLeading)
    }
    .background(hovering ? SerenityPalette.panelBackgroundRaised : SerenityPalette.panelBackground, in: shape)
    .clipShape(shape)
    .overlay(shape.strokeBorder(selected ? SerenityPalette.accent : hovering ? SerenityPalette.textSecondary.opacity(0.4) : SerenityPalette.border, lineWidth: selected ? 1.5 : 1))
    .contentShape(shape)
    .onTapGesture(perform: look)
    .simultaneousGesture(TapGesture(count: 2).onEnded { if !added { add() } })
    .overlay(alignment: .topTrailing) { mark.padding(6) }
    .onDrag { GymDrag.library(entry.picked).provider }
    .onHover { hovering = $0 }
    .task(id: hovering) {
      playing = false
      guard hovering, (try? await Task.sleep(for: .milliseconds(140))) != nil else { return }
      playing = true
    }
    .accessibilityElement(children: .contain)
    .accessibilityLabel(entry.name)
    .accessibilityAddTraits(selected ? .isSelected : [])
    .accessibilityAction(named: "Show") { look() }
  }

  private var weight: String? {
    entry.lastWeight.flatMap { $0 > 0 ? "\(WorkoutFormat.weight($0)) kg" : nil }
  }

  private var mark: some View {
    let shape = RoundedRectangle(cornerRadius: 8, style: .continuous)
    return Button { added ? look() : add() } label: {
      Image(systemName: added ? "checkmark" : swapping ? "arrow.left.arrow.right" : "plus")
        .font(SerenityType.scaledSystem(size: 12, weight: .bold))
        .foregroundStyle(added ? Color.white : SerenityPalette.textPrimary)
        .frame(width: 26, height: 26)
        .background(added ? SerenityPalette.routineAccent : SerenityPalette.windowBackground.opacity(0.75), in: shape)
        .overlay(shape.stroke(added ? .clear : SerenityPalette.border, lineWidth: 1))
        .contentShape(shape)
    }
    .buttonStyle(.plain)
    .hoverCursor(.pointingHand)
    .accessibilityLabel(added ? "\(entry.name) is in this session" : swapping ? "Swap in \(entry.name)" : "Add \(entry.name)")
  }
}

// MARK: - Starting points

struct WorkoutStarterCard: View {
  let starter: WorkoutStarter
  let selected: Bool
  let action: () -> Void

  var body: some View {
    let sessions = starter.sessions(), shape = RoundedRectangle(cornerRadius: 12, style: .continuous)
    Button(action: action) {
      VStack(alignment: .leading, spacing: 7) {
        HStack(alignment: .firstTextBaseline, spacing: 7) {
          Text(starter.rawValue)
            .font(SerenityType.scaledSystem(size: 15, weight: .semibold))
            .foregroundStyle(SerenityPalette.textPrimary)
          Text(starter == .empty ? "one session, you fill it" : "\(sessions.count) sessions")
            .font(SerenityType.scaledSystem(size: 13, weight: .regular))
            .foregroundStyle(SerenityPalette.textSecondary)
        }
        if starter != .empty {
          HStack(alignment: .top, spacing: 10) {
            // By place: the ids are new each time, which would reload the pictures.
            ForEach(Array(sessions.enumerated()), id: \.offset) { _, session in
              VStack(alignment: .leading, spacing: 4) {
                Text(session.name)
                  .font(SerenityType.scaledSystem(size: 12, weight: .regular))
                  .foregroundStyle(SerenityPalette.textSecondary)
                HStack(spacing: 3) {
                  ForEach(Array(session.exercises.prefix(3).enumerated()), id: \.offset) { _, exercise in
                    ExerciseDrawingView(libraryId: exercise.libraryId, size: 30, cornerRadius: 6)
                  }
                }
              }
              .frame(maxWidth: .infinity, alignment: .leading)
            }
          }
        }
      }
      .padding(12)
      .frame(maxWidth: .infinity, alignment: .leading)
      .background(SerenityPalette.panelBackgroundRaised, in: shape)
      .overlay(shape.strokeBorder(selected ? SerenityPalette.accent : SerenityPalette.thinBorder, lineWidth: selected ? 1.5 : 1))
      .contentShape(shape)
    }
    .buttonStyle(.plain)
    .hoverCursor(.pointingHand)
    .accessibilityAddTraits(selected ? .isSelected : [])
  }
}
