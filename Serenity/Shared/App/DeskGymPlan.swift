import SwiftUI

/// The plan: its sessions at the left, the body and every exercise at the right.
struct DeskPlanFace: View {
  @EnvironmentObject private var appState: AppState
  @ObservedObject var gym: DeskGymModel
  let past: [WorkoutEntity]
  @Environment(\.deskIsTight) private var isTight

  var body: some View {
    if let draft = gym.draft {
      HStack(alignment: .top, spacing: 26) {
        ScrollView {
          VStack(alignment: .leading, spacing: 0) {
            DeskSessions(gym: gym, draft: draft, past: past)
            HStack(spacing: 6) {
              Text("Sets in a week").look(DeskText.nav).foregroundStyle(DeskLook.mid).accessibilityAddTraits(.isHeader)
              Spacer(minLength: 0)
              DeskOften(id: "plan", schedule: draft.schedule, part: draft.timeOfDay) { often in gym.edit(appState, "\(draft.title), \(DeskGymWords.often(often).lowercased())") { $0.schedule = often } } at: { part in gym.edit(appState, "\(draft.title), \(DeskWords.part(part).lowercased())") { $0.timeOfDay = part } }
            }
            .padding(.top, 26)
            .padding(.bottom, 10)
            DeskBalance(sets: GymPlan.sets(draft.sessions.flatMap(\.exercises).map { ($0.libraryId, $0.sets) }))
            if isTight { DeskPlanStage(gym: gym, draft: draft, size: .small).padding(.top, 26); DeskLibrary(gym: gym, draft: draft, scrolls: false) }
          }
          .padding(.horizontal, 12)
          .padding(.bottom, 40)
        }
        .modifier(DeskLibraryInView(gym: gym))
        .padding(.horizontal, -12)
        .scrollIndicators(.never)
        if !isTight {
          VStack(alignment: .leading, spacing: 0) {
            DeskPlanStage(gym: gym, draft: draft, size: gym.showsLibrary ? .small : .large)
            DeskLibrary(gym: gym, draft: draft)
          }
          .padding(.bottom, gym.showsLibrary ? 0 : 24)
          .frame(width: 350)
        }
      }
      .modifier(DeskGymDragging(gym: gym))
    }
  }
}

/// The body shows what is pointed at, else the exercise that is open.
private struct DeskPlanStage: View {
  @EnvironmentObject private var appState: AppState
  @ObservedObject var gym: DeskGymModel
  let draft: GymPlanDraft
  let size: DeskStage.Size

  var body: some View {
    let chosen = draft.exercise.map { PickedExercise(libraryId: $0.libraryId, name: $0.name) }, picked = gym.look ?? chosen ?? PickedExercise(libraryId: "0122", name: "Barbell Squat")
    let key = WorkoutExerciseKey(libraryId: picked.libraryId, name: picked.name), kg = draft.planned(key)?.weight ?? GymPlan.lastWeight(key, before: "9999", in: appState.workouts)
    DeskStage(picked: picked, kg: kg, size: size) { gym.target = GymDetailTarget(libraryId: picked.libraryId, name: picked.name, kg: kg) }
  }
}

// MARK: - Sessions and their exercises

struct DeskSessions: View {
  @EnvironmentObject private var appState: AppState
  @ObservedObject var gym: DeskGymModel
  let draft: GymPlanDraft
  var past: [WorkoutEntity] = []

  var body: some View {
    VStack(alignment: .leading, spacing: 0) {
      HStack(alignment: .top, spacing: 8) {
        SerenityFlowLayout(spacing: 2) {
          ForEach(draft.sessions) { session in tab(session) }
          DeskDots(id: "session-more", label: "More for \(draft.session.name)") { more }.frame(height: 30)
          DeskIconButton(icon: .plus, label: "Add a session", size: 28, iconSize: 16) {
            gym.look = nil
            gym.edit(appState, "Added a session") { $0.addSession() }
            gym.renames = .session
          }
          .frame(height: 30)
        }
        .padding(.leading, -4)
        Spacer(minLength: 0)
        if !draft.session.exercises.isEmpty { Text(verbatim: "\(GymPlan.minutes(draft.session, workouts: past)) min").look(DeskText.detail).monospacedDigit().foregroundStyle(DeskLook.dim).frame(height: 30) }
      }
      .padding(.bottom, 8)
      if gym.renames == .session, draft.selfNamed.contains(draft.sessionId) {
        VStack(alignment: .leading, spacing: 3) {
          SerenityFlowLayout(spacing: 4) { ForEach(draft.suggestedNames, id: \.self) { name in Button(name) { rename(name) }.buttonStyle(DeskQuietStyle(height: 27, padding: 10, text: DeskText.detail)) } }
          Text("or leave it, and it is named after what you add").look(DeskText.small).foregroundStyle(DeskLook.dim).padding(.horizontal, 2)
        }
        .padding(.bottom, 10)
      }
      VStack(spacing: 0) {
        let exercises = draft.session.exercises, moving = exercises.filter { $0.id != gym.drag?.from }
        ForEach(exercises) { exercise in
          DeskPlannedRow(gym: gym, draft: draft, exercise: exercise)
            .opacity(gym.drag?.from == exercise.id ? 0.35 : 1)
            .overlay(alignment: .top) { if let at = gym.drag?.at, moving.indices.contains(at), moving[at].id == exercise.id { line.offset(y: -1) } }
            .overlay(alignment: .bottom) { if gym.drag?.at == moving.count, exercise.id == moving.last?.id { line.offset(y: 1) } }
            .onGeometryChange(for: CGRect.self) { $0.frame(in: .named(DeskGymDragging.space)) } action: { gym.frames[exercise.id] = $0 }
        }
        if exercises.isEmpty {
          Text("Drag an exercise here, or press plus beside one.").look(DeskText.body).foregroundStyle(gym.drag?.at == nil ? DeskLook.dim : DeskLook.ink)
            .frame(maxWidth: .infinity).padding(.vertical, 22)
            .overlay(RoundedRectangle(cornerRadius: 10, style: .continuous).strokeBorder(gym.drag?.at == nil ? DeskLook.hairline : DeskLook.accent, lineWidth: 1))
            .padding(.horizontal, 12)
        }
      }
      .padding(.horizontal, -12)
      .onGeometryChange(for: CGRect.self) { $0.frame(in: .named(DeskGymDragging.space)) } action: { gym.frames["list"] = $0 }
    }
  }

  private var line: some View { Capsule().fill(DeskLook.accent).frame(height: 2).padding(.horizontal, 12) }

  @ViewBuilder
  private func tab(_ session: WorkoutSession) -> some View {
    let isOn = session.id == draft.session.id
    if isOn, gym.renames == .session {
      DeskNaming(was: draft.selfNamed.contains(session.id) ? "" : session.name, prompt: "Name it", done: rename, leave: { gym.renames = nil }).frame(width: 130)
    } else {
      Button {
        if isOn { gym.renames = .session } else { gym.closeLibrary(); gym.renames = nil; gym.edit(appState) { $0.choose(session: session.id) } }
      } label: {
        HStack(spacing: 6) {
          Text(verbatim: session.name).frame(maxWidth: 340)
          if isOn { SerenityIconView(.pen, size: 13).opacity(0.45) }
        }
      }
      .buttonStyle(DeskQuietStyle(look: isOn ? .filled : .plain, text: DeskText.style(14)))
      .help(isOn ? "Click to rename" : "")
      .accessibilityAddTraits(isOn ? .isSelected : [])
    }
  }

  private func rename(_ name: String) {
    guard gym.renames == .session else { return }
    gym.renames = nil
    let name = name.trimmingCharacters(in: .whitespacesAndNewlines)
    guard !name.isEmpty else { return }
    gym.edit(appState, "Renamed to \(name)") { $0.rename(name) }
  }

  private var more: some View {
    let name = draft.session.name
    return VStack(spacing: 0) {
      DeskAct("Rename") { gym.renames = .session }
      DeskAct("Duplicate") { gym.look = nil; gym.edit(appState, "Copied \(name)") { $0.duplicateSession() } }
      if draft.index > 0 { DeskAct("Move left") { gym.edit(appState, "New order") { $0.moveSession(by: -1) } } }
      if draft.index < draft.sessions.count - 1 { DeskAct("Move right") { gym.edit(appState, "New order") { $0.moveSession(by: 1) } } }
      if draft.sessions.count > 1 { DeskAct("Delete session") { gym.look = nil; gym.edit(appState, "Deleted \(name)") { $0.removeSession() } } }
    }
  }
}

/// A planned exercise: sets, repeats and weight, changed where they stand.
private struct DeskPlannedRow: View {
  @EnvironmentObject private var appState: AppState
  @EnvironmentObject private var desk: DeskModel
  @ObservedObject var gym: DeskGymModel
  let draft: GymPlanDraft
  let exercise: PlannedExercise
  @State private var isOver = false

  var body: some View {
    let picked = PickedExercise(libraryId: exercise.libraryId, name: exercise.name), isOn = gym.look.map { $0 == picked } ?? (draft.exerciseId == exercise.id)
    let kg = exercise.weight ?? GymPlan.lastWeight(exercise.key, before: "9999", in: appState.workouts), menu = "planned-\(exercise.id)", isOpen = desk.menu?.id == menu
    let shows = isOver || isOpen
    // Without a pointer the steps always show.
    let isApart = isOver || DeskStep.rest > 0
    HStack(spacing: 7) {
      Text(verbatim: exercise.name).look(DeskText.row).foregroundStyle(DeskLook.ink).fixedSize(horizontal: false, vertical: true).padding(.vertical, 5).frame(maxWidth: .infinity, alignment: .leading)
      // The two numbers stand together, and part when the pointer brings their steps.
      HStack(spacing: 0) {
        amount(exercise.sets, "sets") { $0.stepSets($1) }.offset(x: isApart ? 0 : 13)
        Text(verbatim: "×").look(DeskText.style(14)).foregroundStyle(DeskLook.dim).opacity(isApart ? 0 : 1).fixedSize().frame(width: 8)
        amount(exercise.reps, "repeats") { $0.stepReps($1) }.offset(x: isApart ? 0 : -13)
      }
      .animation(SerenityLook.Motion.ease(0.2), value: isOver)
      if GymPlan.takesWeight(exercise.libraryId) {
        HStack(spacing: 4) {
          DeskNumber(value: kg ?? 0, name: "Weight for \(exercise.name), in kg", step: exercise.weightStep, width: 38, ink: DeskLook.mid) { typed in change { $0.weight = min(typed, 500) } }
          Text("kg").look(DeskText.detail).foregroundStyle(DeskLook.dim)
        }
        .frame(width: 66, height: 28)
        .overlay(RoundedRectangle(cornerRadius: 7, style: .continuous).strokeBorder(DeskLook.ink.opacity(shows ? 0.16 : 0), lineWidth: 1).allowsHitTesting(false))
        .help("Type it, or use the up and down arrows")
      } else {
        Text("Body").look(DeskText.detail).foregroundStyle(DeskLook.dim).frame(width: 66, height: 28)
      }
      Button { desk.menu = isOpen ? nil : DeskMenu(id: menu, width: 216, content: AnyView(more)) } label: { SerenityIconView(.more, size: 15, line: 2.4).foregroundStyle(DeskLook.dim).opacity(shows ? 1 : DeskStep.rest).frame(width: 24, height: 28).contentShape(Rectangle()) }
        .buttonStyle(.plain)
        .anchorPreference(key: DeskMenuKey.self, value: .bounds) { isOpen ? $0 : nil }
        .accessibilityLabel("More for \(exercise.name)")
        .padding(.trailing, -6)
    }
    .padding(.horizontal, 12)
    .frame(minHeight: 46)
    .background(isOn ? DeskLook.raised : isOver ? DeskLook.hover : .clear, in: RoundedRectangle(cornerRadius: 10, style: .continuous))
    .contentShape(Rectangle())
    .onHover { over in isOver = over; if over { gym.point(at: picked) } else { gym.unpoint() } }
    .onTapGesture { gym.closeLibrary(); gym.edit(appState) { $0.exerciseId = exercise.id } }
    .modifier(DeskDragSource(gym: gym, picked: picked, from: exercise.id))
    .accessibilityElement(children: .contain)
  }

  private func amount(_ value: Int, _ name: String, _ step: @escaping (inout PlannedExercise, Int) -> Void) -> some View {
    HStack(spacing: 0) {
      DeskStep(sign: "−", name: "Fewer \(name)", width: 17, isShown: isOver) { change { step(&$0, -1) } }
      Text(verbatim: "\(value)").look(DeskText.style(14)).monospacedDigit().foregroundStyle(DeskLook.mid).frame(minWidth: 20)
      DeskStep(sign: "+", name: "More \(name)", width: 17, isShown: isOver) { change { step(&$0, 1) } }
    }
    .accessibilityElement(children: .contain)
    .accessibilityLabel("\(value) \(name)")
  }

  private func change(_ edit: (inout PlannedExercise) -> Void) { gym.edit(appState) { draft in draft.change(exercise.id, edit) } }

  private var more: some View {
    let list = draft.session.exercises, at = list.firstIndex { $0.id == exercise.id } ?? 0
    return VStack(spacing: 0) {
      DeskAct("How to") { gym.target = GymDetailTarget(libraryId: exercise.libraryId, name: exercise.name, kg: exercise.weight) }
      DeskAct("Swap") { gym.picking = .plan(exercise) }
      if at > 0 { DeskAct("Move up") { gym.edit(appState, "New order") { $0.move(exercise.id, to: list[at - 1].id) } } }
      if at < list.count - 1 { DeskAct("Move down") { gym.edit(appState, "New order") { $0.move(exercise.id, to: list[at + 1].id) } } }
      ForEach(draft.sessions.filter { $0.id != draft.sessionId }) { other in DeskAct("Move to \(other.name)") { gym.look = nil; gym.edit(appState, "\(exercise.name) is in \(other.name)") { $0.move(exercise.id, toSession: other.id) } } }
      if GymPlan.takesWeight(exercise.libraryId) {
        HStack(spacing: 2) {
          Text("Step").look(DeskText.nav).foregroundStyle(DeskLook.dim)
          Spacer(minLength: 0)
          ForEach([1.0, 2, 2.5, 5, 10], id: \.self) { step in
            Button(WorkoutFormat.weight(step)) { desk.menu = nil; change { $0.weightStep = step } }.buttonStyle(DeskQuietStyle(look: exercise.weightStep == step ? .filled : .plain, height: 26, padding: 6, text: DeskText.detail))
          }
        }
        .padding(.leading, 9).padding(.vertical, 2).help("How far the weight moves with each step, in kg")
      }
      DeskAct("Take out") { gym.look = nil; gym.edit(appState, "\(exercise.name) is out of \(draft.session.name)") { $0.remove(exercise.id) } }
    }
  }
}

struct DeskBalance: View {
  let sets: [MuscleGroup: Int]

  var body: some View {
    let most = Double(max(12, sets.values.max() ?? 0))
    VStack(spacing: 0) {
      ForEach(MuscleGroup.allCases) { group in
        HStack(spacing: 10) {
          Text(verbatim: group.rawValue).frame(width: 78, alignment: .leading)
          GeometryReader { box in
            Capsule().fill(DeskLook.pressed)
            Capsule().fill(DeskLook.ink).frame(width: Double(sets[group] ?? 0) / most * box.size.width)
          }
          .frame(height: 4)
          Text(verbatim: "\(sets[group] ?? 0)").monospacedDigit().frame(width: 24, alignment: .trailing)
        }
        .look(DeskText.detail).foregroundStyle(DeskLook.mid).frame(height: 25)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("\(group.rawValue), \(sets[group] ?? 0) sets")
      }
    }
    .animation(SerenityLook.Motion.ease(0.4), value: sets)
  }
}

// MARK: - Every exercise

/// The box for adding an exercise. What there is to choose from shows once it is clicked, or while the session is empty.
struct DeskLibrary: View {
  @EnvironmentObject private var appState: AppState
  @ObservedObject var gym: DeskGymModel
  let draft: GymPlanDraft
  /// Its own scrolling part, or a piece of a page that scrolls.
  var scrolls = true

  @State private var query = ""
  @State private var scope = ExerciseCatalogue.Scope.all
  @State private var gear: ExerciseGear?
  @State private var catalogue: ExerciseCatalogue?

  var body: some View {
    let results = gym.showsLibrary ? catalogue?.results(query, scope: scope, gear: gear) ?? [] : []
    VStack(alignment: .leading, spacing: 0) {
      Group {
        if gym.showsLibrary {
          DeskExerciseFilter(query: $query, scope: $scope, gear: $gear, prompt: "Add an exercise", startsTyping: gym.finds, done: done).padding(.bottom, 4)
        } else {
          Button { gym.openLibrary() } label: {
            HStack(spacing: 9) { SerenityIconView(.find, size: 16); Text("Add an exercise").look(DeskText.body) }.foregroundStyle(DeskLook.dim).modifier(DeskFindBox())
          }
          .buttonStyle(.plain)
        }
      }
      .padding(.top, 14)
      .id(DeskLibraryInView.box)
      if !gym.showsLibrary { EmptyView() } else if scrolls { ScrollView { list(results).padding(.bottom, 24) }.scrollIndicators(.never).padding(.horizontal, -8) } else { list(results).padding(.horizontal, -8) }
    }
    .onAppear { if catalogue == nil { catalogue = ExerciseCatalogue(workouts: appState.workouts, plans: appState.routines.compactMap(\.plan)) } }
    .onChange(of: gym.showsLibrary) { if !gym.showsLibrary { (query, scope, gear) = ("", .all, nil) } }
  }

  private var done: (() -> Void)? { draft.session.exercises.isEmpty ? nil : { gym.closeLibrary() } }

  private func list(_ results: [ExerciseCatalogue.Entry]) -> some View {
    LazyVStack(alignment: .leading, spacing: 0) {
      ForEach(results) { entry in
        DeskExerciseRow(entry: entry, isThere: draft.planned(entry.key) != nil, isShown: gym.look == entry.picked, show: { gym.look = entry.picked }) { gym.add(entry.picked, in: appState) }
          .onHover { over in if over { gym.point(at: entry.picked) } else { gym.unpoint() } }
          .modifier(DeskDragSource(gym: gym, picked: entry.picked, from: nil))
      }
      if let own = catalogue?.ownName(query) { DeskOwnExercise(name: own) { gym.add(PickedExercise(libraryId: nil, name: own), in: appState); query = "" } }
      if results.isEmpty, query.isEmpty { Text("Nothing here.").look(DeskText.body).foregroundStyle(DeskLook.dim).padding(10) }
    }
  }
}

/// Under a long plan the list would open out of sight, so the page moves up to it.
private struct DeskLibraryInView: ViewModifier {
  static let box = "library-box"
  @ObservedObject var gym: DeskGymModel

  func body(content: Content) -> some View {
    ScrollViewReader { scroll in
      content.onChange(of: gym.showsLibrary) { if gym.showsLibrary { withAnimation(SerenityLook.Motion.ease(0.3)) { scroll.scrollTo(Self.box, anchor: UnitPoint(x: 0.5, y: 0.4)) } } }
    }
  }
}

// MARK: - Dragging

/// Lets a row be dragged into the session, or to another place in it.
private struct DeskDragSource: ViewModifier {
  @EnvironmentObject private var appState: AppState
  let gym: DeskGymModel
  let picked: PickedExercise
  let from: String?

  func body(content: Content) -> some View {
#if os(macOS)
    content.gesture(drag(6))
#else
    // A finger scrolls; holding it still picks the row up.
    content.gesture(LongPressGesture(minimumDuration: 0.28).sequenced(before: drag(0)))
#endif
  }

  private func drag(_ distance: CGFloat) -> some Gesture {
    DragGesture(minimumDistance: distance, coordinateSpace: .named(DeskGymDragging.space))
      .onChanged { gym.dragged(picked, from: from, to: $0.location) }
      .onEnded { _ in withAnimation(SerenityLook.Motion.ease(0.3)) { gym.drop(appState) } }
  }
}

/// The page something is dragged over, with its name at the pointer.
struct DeskGymDragging: ViewModifier {
  static let space = "desk.gym"
  @ObservedObject var gym: DeskGymModel

  func body(content: Content) -> some View {
    content
      .coordinateSpace(.named(Self.space))
      .overlay(alignment: .topLeading) {
        if let drag = gym.drag {
          Text(verbatim: drag.picked.name).look(DeskText.style(14, .medium)).foregroundStyle(DeskLook.panel).lineLimit(1)
            .padding(.horizontal, 12).frame(height: 32).background(DeskLook.ink, in: RoundedRectangle(cornerRadius: 8, style: .continuous))
            .fixedSize().offset(x: drag.place.x + 12, y: drag.place.y + 10).allowsHitTesting(false)
        }
      }
  }
}

// MARK: - A new workout

/// A new workout: its plan open to change before it exists, and the body large beside it.
struct DeskNewWorkout: View {
  @EnvironmentObject private var appState: AppState
  @ObservedObject var gym: DeskGymModel
  let draft: GymPlanDraft
  @FocusState private var names: Bool
  @Environment(\.deskIsTight) private var isTight

  var body: some View {
    let minutes = draft.session.exercises.isEmpty ? 0 : GymPlan.minutes(draft.session)
    VStack(alignment: .leading, spacing: 0) {
      VStack(alignment: .leading, spacing: 0) {
        HStack(alignment: .bottom, spacing: 20) {
          VStack(alignment: .leading, spacing: 0) {
            DeskBack(name: "Routines") { gym.cancelMaking(appState) }
            TextField("", text: Binding(get: { gym.draft?.title ?? "" }, set: { gym.draft?.title = $0 }), prompt: Text("Name this workout").foregroundStyle(DeskLook.dim))
              .textFieldStyle(.plain).look(DeskText.title).foregroundStyle(DeskLook.ink).focused($names).onSubmit { names = false }.frame(height: 32).accessibilityLabel("Name of the workout")
          }
          DeskFigure(line: draft.session.name, number: "\(minutes)", unit: "min")
        }
        .frame(height: 64, alignment: .bottom)
        DeskTiles(tiles: WorkoutStarter.allCases.map(tile), selected: draft.starter?.rawValue ?? "") { id in if let starter = WorkoutStarter(rawValue: id) { withAnimation(SerenityLook.Motion.ease(0.36)) { gym.start(from: starter, in: appState) } } }
          .padding(.top, 20)
      }
      HStack(alignment: .top, spacing: 26) {
        ScrollView {
          VStack(alignment: .leading, spacing: 0) {
            DeskSessions(gym: gym, draft: draft)
            if isTight { DeskPlanStage(gym: gym, draft: draft, size: .small).padding(.top, 18) }
            DeskLibrary(gym: gym, draft: draft, scrolls: false)
          }
          .padding(.horizontal, 12)
          .padding(.bottom, 24)
        }
        .modifier(DeskLibraryInView(gym: gym))
        .scrollIndicators(.never)
        .overlay(alignment: .bottom) { LinearGradient(colors: [DeskLook.panel.opacity(0), DeskLook.panel], startPoint: .top, endPoint: .bottom).frame(height: 22).allowsHitTesting(false) }
        .padding(.horizontal, -12)
        if !isTight { DeskPlanStage(gym: gym, draft: draft, size: .large).frame(width: 350) }
      }
      .modifier(DeskGymDragging(gym: gym))
      .padding(.top, 18)
      .frame(maxHeight: .infinity, alignment: .top)
      HStack(spacing: 6) {
        Button("Create workout") { create() }.buttonStyle(DeskQuietStyle(look: .strong))
        Button("Cancel") { gym.cancelMaking(appState) }.buttonStyle(DeskQuietStyle(look: .faint, padding: 10))
        Spacer(minLength: 0)
        DeskOften(id: "new", schedule: draft.schedule, part: draft.timeOfDay) { often in gym.draft?.schedule = often } at: { part in gym.draft?.timeOfDay = part }
      }
      .padding(.vertical, 14)
    }
    .padding(EdgeInsets(top: 30, leading: DeskPage.edge, bottom: 0, trailing: DeskPage.edge))
    .deskColumn()
  }

  private func tile(_ starter: WorkoutStarter) -> DeskTile {
    let count = starter.sessions().count
    return DeskTile(id: starter.rawValue, name: starter.rawValue, number: starter == .empty ? "0" : "\(count)", unit: starter == .empty ? "you fill it" : "sessions")
  }

  private func create() {
    guard let made = gym.draft else { return }
    Task { if let id = await appState.make(made) { withAnimation(SerenityLook.Motion.ease(0.36)) { gym.enter(id) } } }
  }
}
