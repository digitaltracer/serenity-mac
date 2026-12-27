#if os(iOS)
import SwiftUI

/// Making a workout and changing one: the same screen, a copy until it is saved.
extension PhoneGymView {
  var listTitle: String {
    if let id = model.swapping, let name = model.plan?.session.exercises.first(where: { $0.id == id })?.name { return "Instead of \(name.lowercased())" }
    return "Add to \(model.plan?.session.name ?? "the session")"
  }

  func edit(swapping: String? = nil) {
    guard let routine else { return }
    let id = swapping ?? model.openID, draft = GymPlanDraft(routine: routine, sessionId: session?.id, exerciseId: id)
    open(plan: draft, start: draft)
    if let swapping { openList(swapping: swapping) }
  }

  func open(plan: GymPlanDraft, start: GymPlanDraft) {
    model.plan = plan
    model.planStart = start
    model.previewed = nil
    model.isListing = false
    model.swapping = nil
    model.isSearching = false
    model.openID = nil
    withAnimation(moving(SerenityLook.Motion.ease(0.62))) { model.mode = .plan }
  }

  func openList(swapping: String? = nil) {
    model.swapping = swapping
    model.previewed = nil
    withAnimation(moving(SerenityLook.Motion.sheet)) { model.isListing = true }
  }

  func closeList() {
    model.previewed = nil
    model.swapping = nil
    model.isSearching = false
    withAnimation(moving(SerenityLook.Motion.sheet)) { model.isListing = false }
  }

  private func leavePlan() {
    model.isListing = false
    model.previewed = nil
    if let close, routineId == nil { return close() }
    backToPage()
  }

  func cancelPlan() {
    guard let plan = model.plan, let start = model.planStart else { return leavePlan() }
    leavePlan()
    guard !plan.isSame(as: start) else { return }
    if routineId != nil {
      appState.offerUndo("Changes not saved") { open(plan: plan, start: start) }
    } else {
      appState.showToast("Not created")
    }
  }

  private func savePlan() {
    guard var plan = model.plan, let start = model.planStart else { return }
    let name = plan.title.trimmingCharacters(in: .whitespacesAndNewlines)
    guard routineId == nil || !name.isEmpty else { return appState.showToast("It needs a name") }
    plan.title = name.isEmpty ? (plan.starter == .empty ? "New workout" : plan.starter?.rawValue ?? "New workout") : name
    guard let routineId, var updated = routine else {
      Task {
        guard let id = await appState.saveRoutine(nil, title: plan.title, schedule: plan.schedule, timeOfDay: plan.timeOfDay, kind: .workout, starter: .empty) else { return }
        await appState.updatePlan(routineId: id) { $0.sessions = plan.sessions }
        leavePlan()
        appState.offerUndo("Added \(plan.title)") { [weak appState] in await appState?.deleteRoutine(id: id) }
      }
      return
    }
    let changed = !plan.isSame(as: start)
    leavePlan()
    guard changed else { return }
    updated.title = plan.title
    updated.schedule = plan.schedule
    updated.timeOfDay = plan.timeOfDay
    var stored = updated.plan ?? WorkoutPlan()
    stored.sessions = plan.sessions
    updated.plan = stored
    model.weights = [:]
    Task { await appState.undoable("\(plan.title) changed", [.routine(routineId)]) { await appState.updateRoutine(updated) } }
  }

  // MARK: The screen

  func planSheet(_ places: GymPlaces, bottom: CGFloat) -> some View {
    let top = model.isSearching ? places.bar + 50 : model.isListing ? places.listTop : places.planHorizon
    return ZStack(alignment: .bottom) {
      if model.plan != nil {
        if model.isListing {
          GymExerciseList(there: { model.plan?.planned($0) != nil }, shown: $model.previewed, types: $model.isSearching, swaps: model.swapping != nil, foot: bottom, picked: pick)
            .transition(.opacity)
        } else {
          GymPlanForm(model: model, day: day, foot: max(bottom, 20) + 88, addExercise: { openList() }, swap: { openList(swapping: $0) }, detail: { detail = $0 }, delete: routineId == nil ? nil : { confirmsDelete = true })
            .transition(.opacity)
          if !model.isTyping { planButtons(bottom: bottom).transition(.opacity) }
        }
      }
    }
    .frame(width: places.size.width)
    .background(PhoneLook.background)
    .clipShape(UnevenRoundedRectangle(topLeadingRadius: 30, topTrailingRadius: 30, style: .circular))
    .padding(.top, top)
    .animation(moving(SerenityLook.Motion.ease(0.6)), value: top)
    .confirmationDialog("Delete \(routine?.title ?? "this workout")?", isPresented: $confirmsDelete, titleVisibility: .visible) {
      Button("Delete workout", role: .destructive) { deleteRoutine() }
    } message: {
      Text("Its ticks, sessions and workouts go with it, on every device.")
    }
  }

  private func planButtons(bottom: CGFloat) -> some View {
    HStack(spacing: 8) {
      Button { openList() } label: {
        HStack(spacing: 8) {
          SerenityIconView(.plus).foregroundStyle(PhoneLook.sun).frame(width: 20, height: 20)
          Text("Add exercise").look(PhoneText.row).foregroundStyle(PhoneLook.ink).lineLimit(1).minimumScaleFactor(0.7)
        }
        .frame(maxWidth: .infinity, minHeight: 52)
        .background(PhoneLook.ink.opacity(0.11), in: Capsule())
        .contentShape(Capsule())
      }
      Button { savePlan() } label: {
        Text(routineId == nil ? "Create workout" : "Save").look(PhoneText.row).foregroundStyle(PhoneLook.background).lineLimit(1).minimumScaleFactor(0.7)
          .frame(maxWidth: .infinity, minHeight: 52)
          .background(PhoneLook.ink, in: Capsule())
          .contentShape(Capsule())
      }
    }
    .buttonStyle(.plain)
    .padding(.horizontal, 20)
    .padding(.top, 18)
    .padding(.bottom, max(bottom, 20) + 4)
    .background(LinearGradient(stops: [.init(color: PhoneLook.background.opacity(0), location: 0), .init(color: PhoneLook.background, location: 0.16)], startPoint: .top, endPoint: .bottom))
  }

  /// A tap on plus puts it in or takes it out; while swapping it takes the other's place.
  private func pick(_ picked: PickedExercise) {
    let weight = GymPlan.lastWeight(WorkoutExerciseKey(libraryId: picked.libraryId, name: picked.name), before: day, in: appState.workouts)
    PhoneHaptics.tick()
    model.previewed = picked
    if let id = model.swapping {
      model.plan?.swap(id, for: picked, weight: weight)
      closeList()
    } else {
      withAnimation(moving(SerenityLook.Motion.swapIn)) { model.plan?.toggle(picked, weight: weight) }
    }
  }

  private func deleteRoutine() {
    guard let routineId else { return }
    let name = routine?.title ?? "Workout"
    Task {
      await appState.undoable("Deleted \(name)", [.routine(routineId)]) { await appState.deleteRoutine(id: routineId) }
      if let close { close() } else { dismiss() }
    }
  }
}

// MARK: - The form

private struct GymPlanForm: View {
  @EnvironmentObject private var appState: AppState
  @ObservedObject var model: PhoneGymModel
  let day: String
  let foot: CGFloat
  let addExercise: () -> Void
  let swap: (String) -> Void
  let detail: (GymDetailTarget) -> Void
  let delete: (() -> Void)?

  @State private var renames = false
  @State private var sessionName = ""
  @State private var weightText = ""
  @State private var picksStart = true
  @FocusState private var focus: Field?
  @Environment(\.accessibilityReduceMotion) private var reduceMotion
  private enum Field { case title, session, weight }

  private var plan: GymPlanDraft { model.plan ?? GymPlanDraft(name: "") }
  private func change(_ edit: @escaping (inout GymPlanDraft) -> Void) {
    withAnimation(SerenityLook.Motion.calm(SerenityLook.Motion.row, reduceMotion)) { if var plan = model.plan { edit(&plan); model.plan = plan } }
  }

  var body: some View {
    let plan = plan
    ScrollView {
      VStack(alignment: .leading, spacing: 0) {
        TextField("Name this workout", text: Binding(get: { model.plan?.title ?? "" }, set: { model.plan?.title = $0 }))
          .look(SerenityLook.TextStyle(size: 22, weight: .medium, tracking: -0.02, scalesWith: .title3, growth: 1.5))
          .foregroundStyle(PhoneLook.ink)
          .focused($focus, equals: .title)
          .submitLabel(.done)
          .frame(minHeight: 46)
          .padding(.horizontal, 8)
        if plan.routineId == nil, picksStart {
          PhoneChoices(choices: WorkoutStarter.allCases.map { ($0.rawValue, $0) }, selected: plan.starter, edge: 16) { starter in change { $0.start(from: starter) } }.padding(.top, 4)
        }
        sessions(plan).padding(.top, 2)
        if renames {
          PhoneChoices(choices: plan.suggestedNames.map { ($0, $0) }, selected: Optional<String>.none, edge: 16) { name in endRename(name) }.padding(.vertical, 6)
        }
        ForEach(plan.session.exercises) { exercise in row(exercise) }
        if plan.session.exercises.isEmpty {
          Text("Nothing in it yet.\nWithout a name, it is called after what you add.").look(PhoneText.note).foregroundStyle(PhoneLook.dim).multilineTextAlignment(.center).frame(maxWidth: .infinity).padding(.vertical, 30)
        }
        heading("How often")
        PhoneChoices(choices: Self.frequencies(with: plan.schedule), selected: plan.schedule, edge: 16) { schedule in change { $0.schedule = schedule } }
        if case .weekdays(let days) = plan.schedule { weekdays(days).padding(.top, 6) }
        heading("When")
        PhoneChoices(choices: [("Morning", .morning), ("Afternoon", .afternoon), ("Evening", .evening), ("Any time", .anytime)], selected: plan.timeOfDay, edge: 16) { time in change { $0.timeOfDay = time } }
        more(plan)
      }
      .padding(.horizontal, 16)
      .padding(.top, 14)
    }
    .safeAreaInset(edge: .bottom, spacing: 0) { Color.clear.frame(height: focus == nil ? foot : 12) }
    .scrollIndicators(.hidden)
    .scrollDismissesKeyboard(.interactively)
    .onDisappear { model.isTyping = false }
    .onChange(of: focus) { old, now in
      model.isTyping = now != nil
      if old == .session, now != .session, renames { endRename(sessionName) }
      if old == .weight, now != .weight { keepWeight() }
    }
    .toolbar {
      ToolbarItemGroup(placement: .keyboard) {
        if focus == .weight {
          Spacer()
          Button("Done") { focus = nil }
        }
      }
    }
  }

  private func heading(_ text: String) -> some View {
    Text(text).look(PhoneText.note).foregroundStyle(PhoneLook.dim).padding(.horizontal, 8).padding(.top, 20).padding(.bottom, 4).accessibilityAddTraits(.isHeader)
  }

  // MARK: Sessions

  private func sessions(_ plan: GymPlanDraft) -> some View {
    HStack(spacing: 10) {
      ScrollViewReader { scroll in
        ScrollView(.horizontal) {
          HStack(spacing: 4) {
            ForEach(plan.sessions) { session in
              let isOn = session.id == plan.session.id
              Group {
                if isOn, renames {
                  TextField("Name it", text: $sessionName).focused($focus, equals: .session).submitLabel(.done).onSubmit { endRename(sessionName) }.frame(width: 168)
                } else {
                  Button {
                    if isOn { beginRename() } else { change { $0.choose(session: session.id) } }
                  } label: {
                    HStack(spacing: 6) {
                      Text(session.name).lineLimit(1).truncationMode(.tail).frame(maxWidth: 190).fixedSize(horizontal: session.name.count < 20, vertical: false)
                      if isOn { SerenityIconView(.pen, size: 15).opacity(0.5) }
                    }
                    .frame(minHeight: 44)
                    .contentShape(Rectangle())
                  }
                  .buttonStyle(.plain)
                  .accessibilityLabel(isOn ? "\(session.name), chosen. Rename" : session.name)
                  .contextMenu {
                    if isOn {
                      Button("Rename") { beginRename() }
                      Button("Copy \(session.name)") { change { $0.duplicateSession() } }
                      if session.id != plan.sessions.first?.id { Button("Move left") { change { $0.moveSession(by: -1) } } }
                      if session.id != plan.sessions.last?.id { Button("Move right") { change { $0.moveSession(by: 1) } } }
                    }
                  }
                }
              }
              .look(isOn ? PhoneText.row : PhoneText.body)
              .foregroundStyle(isOn ? PhoneLook.ink : PhoneLook.dim)
              .padding(.horizontal, 12)
              .frame(minHeight: 44)
              .overlay(alignment: .bottom) { if isOn { PhoneLook.sun.frame(height: 2) } }
              .id(session.id)
            }
            Button {
              picksStart = false
              change { $0.addSession() }
              beginRename()
            } label: { SerenityIconView(.plus).frame(width: 20, height: 20).foregroundStyle(PhoneLook.dim).frame(width: 44, height: 44).contentShape(Rectangle()) }
              .buttonStyle(.plain)
              .accessibilityLabel("Add a session")
          }
        }
        .scrollIndicators(.hidden)
        .onChange(of: plan.session.id, initial: true) { _, id in withAnimation { scroll.scrollTo(id) } }
      }
      if !plan.session.exercises.isEmpty {
        Text("\(GymPlan.minutes(plan.session, workouts: plan.routineId.map(appState.workouts(routineId:)) ?? [])) min").look(PhoneText.note).monospacedDigit().foregroundStyle(PhoneLook.dim).fixedSize().padding(.trailing, 8)
      }
    }
  }

  private func beginRename() {
    sessionName = plan.selfNamed.contains(plan.session.id) ? "" : plan.session.name
    renames = true
    Task { focus = .session }
  }

  private func endRename(_ name: String) {
    guard renames else { return }
    renames = false
    if focus == .session { focus = nil }
    change { $0.rename(name) }
  }

  // MARK: Exercises

  private func row(_ exercise: PlannedExercise) -> some View {
    let isOpen = plan.exerciseId == exercise.id, kg = exercise.weight ?? GymPlan.lastWeight(exercise.key, before: day, in: appState.workouts)
    let hasWeight = GymPlan.takesWeight(exercise.libraryId), group = GymPlan.group(exercise.libraryId)?.rawValue ?? "Yours"
    return VStack(alignment: .leading, spacing: 8) {
      HStack(spacing: 0) {
        Button {
          guard !isOpen else { return }
          focus = nil
          change { $0.exerciseId = exercise.id }
        } label: {
          HStack(spacing: 12) {
            VStack(alignment: .leading, spacing: 1) {
              Text(exercise.name).look(PhoneText.row).foregroundStyle(PhoneLook.ink)
              Text(isOpen ? GymPlan.plates(exercise.libraryId, kg: kg) ?? group : group).look(PhoneText.detail).foregroundStyle(PhoneLook.dim)
            }
            .multilineTextAlignment(.leading)
            .fixedSize(horizontal: false, vertical: true)
            Spacer(minLength: 0)
            if !isOpen {
              Text("\(exercise.sets) × \(exercise.reps)" + (hasWeight && (kg ?? 0) > 0 ? ", \(WorkoutFormat.weight(kg ?? 0)) kg" : "")).look(PhoneText.body).monospacedDigit().foregroundStyle(PhoneLook.dim).fixedSize()
            }
          }
          .frame(minHeight: 56)
          .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityHint(isOpen ? "" : "Opens")
        .draggable(exercise.id)
        if isOpen {
          Menu { actions(exercise) } label: { Image(systemName: "ellipsis").font(.system(size: 17, weight: .medium)).foregroundStyle(PhoneLook.ink.opacity(0.75)).frame(width: 40, height: 44).contentShape(Rectangle()) }.accessibilityLabel("More for \(exercise.name)")
        }
      }
      if isOpen { controls(exercise, kg: kg, hasWeight: hasWeight) }
    }
    .padding(.horizontal, isOpen ? 14 : 8)
    .padding(.vertical, isOpen ? 4 : 0)
    .padding(.bottom, isOpen ? 10 : 0)
    .overlay(alignment: .bottom) { if !isOpen { PhoneLook.hairline.frame(height: 1) } }
    .modifier(PhoneOpenCard(isOpen: isOpen))
    .padding(.vertical, isOpen ? 6 : 0)
    .contextMenu { actions(exercise) }
    .dropDestination(for: String.self) { ids, _ in
      guard let id = ids.first else { return false }
      change { $0.move(id, to: exercise.id) }
      return true
    }
  }

  @ViewBuilder
  private func actions(_ exercise: PlannedExercise) -> some View {
    let list = plan.session.exercises, at = list.firstIndex { $0.id == exercise.id } ?? 0
    if at > 0 { Button("Move up") { change { $0.move(exercise.id, to: list[at - 1].id) } } }
    if at < list.count - 1 { Button("Move down") { change { $0.move(exercise.id, to: list[at + 1].id) } } }
    if plan.sessions.count > 1 {
      Menu("Move to") { ForEach(plan.sessions.filter { $0.id != plan.session.id }) { other in Button(other.name) { change { $0.move(exercise.id, toSession: other.id) } } } }
    }
    Button("Swap") { swap(exercise.id) }
    Button("How to") { detail(GymDetailTarget(libraryId: exercise.libraryId, name: exercise.name, kg: exercise.weight)) }
    Menu("Weight goes up by") { ForEach([0.5, 1, 1.25, 2, 2.5, 5, 10], id: \.self) { step in Button("\(WorkoutFormat.weight(step)) kg\(step == exercise.weightStep ? ", now" : "")") { change { $0.change(exercise.id) { $0.weightStep = step } } } } }
    Button("Take out", role: .destructive) { change { $0.remove(exercise.id) } }
  }

  private func controls(_ exercise: PlannedExercise, kg: Double?, hasWeight: Bool) -> some View {
    VStack(spacing: 8) {
      if hasWeight {
        PhoneStepper(less: "Less weight", more: "More weight", height: 46, fills: true, step: { way in
          focus = nil
          change { $0.change(exercise.id) { $0.weight = min(max(0, (kg ?? 0) + Double(way) * $0.weightStep), 500) } }
        }) {
          HStack(alignment: .firstTextBaseline, spacing: 5) {
            TextField("0", text: Binding(get: { focus == .weight ? weightText : kg.map(WorkoutFormat.weight) ?? "" }, set: { weightText = $0 }))
              .keyboardType(.decimalPad)
              .focused($focus, equals: .weight)
              .font(.system(size: 25, weight: .light)).tracking(-0.75).monospacedDigit()
              .multilineTextAlignment(.trailing)
              .fixedSize()
              .frame(minWidth: 40, alignment: .trailing)
              .accessibilityLabel("Weight in kg")
            Text(isPair(exercise) ? "kg in each hand" : "kg").look(PhoneText.tileUnit).opacity(0.6)
          }
          .contentShape(Rectangle())
          .onTapGesture {
            weightText = kg.map(WorkoutFormat.weight) ?? ""
            focus = .weight
          }
        }
      }
      HStack(spacing: 8) {
        PhoneStepper(less: "Fewer sets", more: "More sets", height: 46, reach: 40, step: { way in change { $0.change(exercise.id) { $0.stepSets(way) } } }) { GymNumber(number: "\(exercise.sets)", unit: exercise.sets == 1 ? "set" : "sets", size: 22, width: 50) }
        PhoneStepper(less: "Fewer reps", more: "More reps", height: 46, reach: 40, step: { way in change { $0.change(exercise.id) { $0.stepReps(way) } } }) { GymNumber(number: "\(exercise.reps)", unit: exercise.reps == 1 ? "rep" : "reps", size: 22, width: 50) }
        Spacer(minLength: 0)
        Button { change { $0.remove(exercise.id) } } label: { SerenityIconView(.bin).frame(width: 36, height: 44).contentShape(Rectangle()) }.buttonStyle(.plain).foregroundStyle(PhoneLook.dim).accessibilityLabel("Take out \(exercise.name)")
      }
    }
    .foregroundStyle(PhoneLook.ink)
  }

  private func isPair(_ exercise: PlannedExercise) -> Bool { ExerciseLibrary.shared.exercise(id: exercise.libraryId).map { ExerciseGear($0) == .dumbbell } ?? false }

  private func keepWeight() {
    guard let id = plan.exerciseId else { return }
    let text = weightText.replacingOccurrences(of: ",", with: ".")
    change { $0.change(id) { $0.weight = Double(text).map { min(max($0, 0), 500) } } }
  }

  // MARK: How often

  private static func frequencies(with now: RoutineSchedule) -> [(title: String, value: RoutineSchedule)] {
    let days: RoutineSchedule = if case .weekdays = now { now } else { .weekdays([2, 4, 6]) }
    return [("Every day", .daily)] + [5, 4, 3, 2].map { ("\($0) times a week", .timesPerWeek($0)) } + [("Once a week", .timesPerWeek(1)), ("Chosen days", days)]
  }

  private func weekdays(_ days: [Int]) -> some View {
    let order = (0..<7).map { (Calendar.current.firstWeekday - 1 + $0) % 7 + 1 }, names = Calendar.current.veryShortStandaloneWeekdaySymbols, full = Calendar.current.standaloneWeekdaySymbols
    return HStack(spacing: 4) {
      ForEach(order, id: \.self) { number in
        let isOn = days.contains(number)
        Button {
          let next = isOn ? days.filter { $0 != number } : (days + [number]).sorted()
          if !next.isEmpty { change { $0.schedule = .weekdays(next) } }
        } label: {
          Text(names[number - 1]).look(PhoneText.note).foregroundStyle(isOn ? PhoneLook.background : PhoneLook.dim).frame(maxWidth: .infinity, minHeight: 44).background(isOn ? PhoneLook.ink : PhoneLook.ink.opacity(0.07), in: Circle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel(full[number - 1])
        .accessibilityAddTraits(isOn ? .isSelected : [])
      }
    }
    .padding(.horizontal, 4)
  }

  @ViewBuilder
  private func more(_ plan: GymPlanDraft) -> some View {
    VStack(alignment: .leading, spacing: 0) {
      if plan.sessions.count > 1 {
        Button("Remove \(plan.session.name)") { change { $0.removeSession() } }.foregroundStyle(PhoneLook.dim).frame(minHeight: 44)
      }
      if let delete { Button("Delete workout", action: delete).foregroundStyle(PhoneLook.late).frame(minHeight: 44) }
    }
    .buttonStyle(.plain)
    .look(PhoneText.body)
    .padding(.horizontal, 8)
    .padding(.top, 18)
  }
}

// MARK: - The list to add from

struct GymExerciseList: View {
  @EnvironmentObject private var appState: AppState
  /// Already in the place this adds to.
  let there: (WorkoutExerciseKey) -> Bool
  @Binding var shown: PickedExercise?
  /// The search field is being typed in.
  @Binding var types: Bool
  let swaps: Bool
  /// The one another is chosen for.
  var hidden: WorkoutExerciseKey?
  @State var scope = ExerciseCatalogue.Scope.all
  var field = PhoneLook.card
  let foot: CGFloat
  let picked: (PickedExercise) -> Void

  @State private var query = ""
  @State private var gear: ExerciseGear?
  @State private var catalogue: ExerciseCatalogue?
  @FocusState private var isTyping: Bool

  var body: some View {
    let results = (catalogue?.results(query, scope: scope, gear: gear) ?? []).filter { $0.key != hidden }
    VStack(spacing: 0) {
      search.padding(.horizontal, 20).padding(.top, 14).padding(.bottom, 8)
      PhoneChoices(choices: [("All", .all), ("Yours", .yours)] + MuscleGroup.allCases.map { ($0.rawValue, .group($0)) }, selected: scope, edge: 16) { scope = $0 }.padding(.horizontal, 16).padding(.bottom, 4)
      ScrollView {
        LazyVStack(spacing: 0) {
          ForEach(results) { entry in row(entry) }
          if let own = catalogue?.ownName(query) {
            Button { picked(PickedExercise(libraryId: nil, name: own)) } label: {
              HStack {
                VStack(alignment: .leading, spacing: 1) {
                  Text("Add “\(own)”").look(PhoneText.row).foregroundStyle(PhoneLook.ink)
                  Text("As your own exercise, without a moving picture").look(PhoneText.detail).foregroundStyle(PhoneLook.dim)
                }
                Spacer()
                SerenityIconView(.plus).foregroundStyle(PhoneLook.ink).frame(width: 44, height: 44)
              }
              .padding(.horizontal, 8)
              .frame(minHeight: 58)
              .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
          }
          if results.isEmpty, catalogue != nil {
            Text(query.isEmpty ? "Nothing here." : "Nothing called “\(query)”.").look(PhoneText.note).foregroundStyle(PhoneLook.dim).padding(.vertical, 28)
          }
        }
        .padding(.horizontal, 16)
        .padding(.bottom, foot + 24)
      }
      .scrollIndicators(.hidden)
      .scrollDismissesKeyboard(.immediately)
    }
    .onChange(of: isTyping) { _, typing in types = typing }
    .onAppear { if catalogue == nil { catalogue = ExerciseCatalogue(workouts: appState.workouts, plans: appState.routines.compactMap(\.plan)) } }
  }

  private var search: some View {
    HStack(spacing: 10) {
      SerenityIconView(.find).frame(width: 22, height: 22)
      TextField("Find an exercise", text: $query)
        .look(SerenityLook.TextStyle(size: 18, growth: 1.5))
        .foregroundStyle(PhoneLook.ink)
        .focused($isTyping)
        .submitLabel(.search)
        .autocorrectionDisabled()
      if !query.isEmpty {
        Button { query = "" } label: { SerenityIconView(.close).frame(width: 32, height: 44).contentShape(Rectangle()) }.buttonStyle(.plain).accessibilityLabel("Clear")
      }
      Menu {
        Picker("Gear", selection: $gear) {
          Text("Any gear").tag(ExerciseGear?.none)
          ForEach(ExerciseGear.allCases) { Text($0.rawValue).tag(Optional($0)) }
        }
      } label: {
        Text(gear?.rawValue ?? "Gear").look(PhoneText.note).foregroundStyle(gear == nil ? PhoneLook.dim : PhoneLook.sun).frame(minHeight: 44).contentShape(Rectangle())
      }
    }
    .foregroundStyle(PhoneLook.dim)
    .padding(.horizontal, 18)
    .frame(minHeight: 54)
    .background(field, in: Capsule())
  }

  private func row(_ entry: ExerciseCatalogue.Entry) -> some View {
    let isThere = there(entry.key), isOn = shown.map { WorkoutExerciseKey(libraryId: $0.libraryId, name: $0.name) } == entry.key
    let exercise = ExerciseLibrary.shared.exercise(id: entry.libraryId)
    let facts = [GymPlan.group(entry.libraryId)?.rawValue ?? "Yours", exercise.map { $0.equipment.first?.lowercased() ?? "no equipment" }, entry.isYours ? entry.history : nil].compactMap { $0 }.joined(separator: ", ")
    return HStack(spacing: 12) {
      Button {
        isTyping = false
        PhoneHaptics.selection()
        shown = entry.picked
      } label: {
        VStack(alignment: .leading, spacing: 1) {
          Text(entry.name).look(PhoneText.row).foregroundStyle(PhoneLook.ink)
          Text(facts).look(PhoneText.detail).foregroundStyle(PhoneLook.dim)
        }
        .multilineTextAlignment(.leading)
        .frame(maxWidth: .infinity, minHeight: 56, alignment: .leading)
        .contentShape(Rectangle())
      }
      .buttonStyle(.plain)
      .accessibilityHint("Shows the movement")
      Button { picked(entry.picked) } label: { SerenityIconView(isThere ? .tick : .plus).foregroundStyle(PhoneLook.ink).frame(width: 44, height: 44).contentShape(Rectangle()) }
        .buttonStyle(.plain)
        .accessibilityLabel("\(swaps ? "Use" : isThere ? "Take out" : "Add") \(entry.name)")
    }
    .padding(.horizontal, isOn ? 14 : 8)
    .background { if isOn { RoundedRectangle(cornerRadius: 22, style: .circular).fill(field) } }
    .overlay(alignment: .bottom) { if !isOn { PhoneLook.hairline.frame(height: 1) } }
  }
}
#endif
