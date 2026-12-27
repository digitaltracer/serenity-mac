#if os(iOS)
import SwiftUI

/// Where things stand on Gym, for a given phone and type size. Sizes are the design's, which is 440 by 956.
struct GymPlaces: Equatable {
  let size: CGSize
  let top: CGFloat
  let figure: CGFloat
  let line: CGFloat

  var bar: CGFloat { top + 3 }
  var words: CGFloat { top + 53 }
  var land: LandscapeLayout {
    LandscapeLayout(width: size.width, height: size.height, horizon: LandscapeLayout.horizon(height: size.height, textBottom: words + figure + 7 + line))
  }
  var k: Double { land.scale }
  /// Above the list while a plan is edited: about a third of the screen, and less while exercises are added.
  var planHorizon: Double { max(335 * k, bar + 44 + 150) }
  var listHorizon: Double { max(316 * k, bar + 44 + 146) }
  var listTop: Double { listHorizon - 24 * k }

  var daySpot: MovementSpot { MovementSpot(x: size.width - 111, foot: 40 * k, width: 276 * k, height: 284 * k, perMetre: 138 * k) }
  var deepSpot: MovementSpot { MovementSpot(x: size.width / 2 + 8, foot: 40 * k, width: size.width - 36, height: 470 * k, perMetre: 204 * k) }
  var planSpot: MovementSpot { MovementSpot(x: size.width * 0.545, foot: 40 * k, width: size.width * 0.7, height: planHorizon - 40 * k - bar - 8, perMetre: 164 * k) }
  var listSpot: MovementSpot { MovementSpot(x: size.width * 0.718, foot: 40 * k, width: size.width * 0.49, height: 196 * k, perMetre: 152 * k) }
}

/// What the Gym scene is doing. The landscape stays, everything on it changes.
@MainActor
final class PhoneGymModel: ObservableObject {
  enum Mode: Equatable { case page, workout(String), summary(String), plan }
  enum Face: String, CaseIterable { case now, week, lift, past }

  @Published var mode = Mode.page
  @Published var face = Face.now
  @Published var openID: String?
  /// The past workout under a finger or opened, by its place on the hill.
  @Published var peeked: Int?
  /// Weights being changed on the page, saved a moment after the last tap.
  @Published var weights: [String: Double] = [:]

  // A workout
  @Published var exerciseId: String?
  @Published var draft = LoggedSet(weight: 0, reps: 10)
  @Published var restEnds: Date?
  @Published var lastLogged: String?
  /// Whether today was ticked before this workout, so throwing it away can untick it.
  var startedUnticked = false

  // A plan
  @Published var plan: GymPlanDraft?
  @Published var planStart: GymPlanDraft?
  @Published var isListing = false
  @Published var isSearching = false
  /// A field of the form is being typed in, so the buttons step aside.
  @Published var isTyping = false
  /// The planned exercise another one is chosen for.
  @Published var swapping: String?
  @Published var previewed: PickedExercise?

  let stage = LandscapeStage()
}

/// A workout routine's own page, and everything that grows out of it.
struct PhoneGymView: View {
  @EnvironmentObject var appState: AppState
  @EnvironmentObject private var pages: PhonePages
  @StateObject var model = PhoneGymModel()
  @ObservedObject var health = PhoneHealthLink.shared
  @Environment(\.accessibilityReduceMotion) var reduceMotion
  @Environment(\.colorScheme) var scheme
  @Environment(\.dismiss) var dismiss
  @ScaledMetric(relativeTo: .largeTitle) private var figureHeight: CGFloat = 76
  @ScaledMetric(relativeTo: .body) private var lineHeight: CGFloat = 22

  /// Nil while a new workout is made.
  let routineId: String?
  var newName = ""
  /// What to begin with, when it is opened from a Start button elsewhere.
  var request: PhoneWorkoutRequest?
  /// Set when it covers another screen: how to leave, and what is underneath.
  var close: (() -> Void)?
  var closeName = "Today"

  @State var detail: GymDetailTarget?
  @State var showsWorkoutList = false
  @State var typesNumbers = false
  @State var keepsChanges = false
  @State var confirmsDelete = false
  @State private var showsWatch = false
  /// The exercise another takes the place of today.
  @State private var swapping: PlannedExercise?
  @State private var correcting: WorkoutCorrection?
  /// The week's body, seen from behind.
  @State private var isTurned = false
  @State private var saving: Task<Void, Never>?
  @State private var hasOpened = false

  func moving(_ animation: Animation) -> Animation? { SerenityLook.Motion.calm(animation, reduceMotion) }

  var routine: RoutineEntity? { routineId.flatMap(appState.routine(id:)) }
  var day: String { appState.workoutDayKey() }
  var past: [WorkoutEntity] { (routineId.map(appState.workouts(routineId:)) ?? []).filter(WorkoutLogic.happened) }
  var today: WorkoutEntity? { routineId.flatMap { appState.todayWorkout(routineId: $0) } }
  /// With what was swapped for today.
  var session: WorkoutSession? { routineId.flatMap { appState.sessionToday(routineId: $0) } }

  var body: some View {
    GeometryReader { box in
      let inset = box.safeAreaInsets
      let places = GymPlaces(size: CGSize(width: box.size.width, height: box.size.height + inset.top + inset.bottom), top: inset.top, figure: min(figureHeight, 76 * 1.15), line: min(lineHeight, 33))
      scene(places, bottom: inset.bottom).ignoresSafeArea()
    }
    .ignoresSafeArea(.keyboard, edges: model.mode == .plan ? [] : .bottom)
    .background(PhoneLook.background.ignoresSafeArea())
    .toolbar(.hidden, for: .navigationBar)
    .toolbar(.hidden, for: .tabBar)
    .navigationBarBackButtonHidden()
    .phoneEdgeSwipe(model.mode == .page && close == nil)
    .sheet(item: $detail) { target in
      GymHowTo(target: target, day: day).environmentObject(appState)
    }
    .sheet(item: $swapping) { exercise in
      GymPickSheet(title: "Instead of \(exercise.name)", note: "Just for today", day: day, instead: PickedExercise(libraryId: exercise.libraryId, name: exercise.name)) { picked in
        swapping = nil
        if let picked = picked.first { swap(exercise, for: picked) }
      }
      .environmentObject(appState)
    }
    .sheet(item: $correcting) { GymCorrectSheet($0, day: day).environmentObject(appState) }
    .sheet(isPresented: $showsWatch) {
      if let routineId {
        NavigationStack {
          PhoneWatchSettingsView(routineId: routineId).toolbar { ToolbarItem(placement: .confirmationAction) { Button("Done") { showsWatch = false } } }
        }
        .environmentObject(appState)
      }
    }
    .onAppear { appState.hidesPhoneBar = model.mode != .page && !isSummary }
    .onDisappear { appState.hidesPhoneBar = false }
    .onChange(of: model.mode) { _, _ in appState.hidesPhoneBar = model.mode != .page && !isSummary }
  }

  var isSummary: Bool { if case .summary = model.mode { return true } else { return false } }
  var training: WorkoutEntity? { if case .workout(let id) = model.mode { return appState.workouts.first { $0.id == id } } else { return nil } }
  var summed: WorkoutEntity? { if case .summary(let id) = model.mode { return appState.workouts.first { $0.id == id } } else { return nil } }

  // MARK: The scene

  private func scene(_ places: GymPlaces, bottom: CGFloat) -> some View {
    let land = places.land, inWorkout = isTraining
    return ZStack(alignment: .topLeading) {
      LandscapeView(stage: model.stage, part: .back)
      LandscapeBody(
        stage: model.stage, clip: shownMovement, kg: showsWeek ? nil : shownWeight,
        spot: model.mode == .plan ? (model.isListing ? places.listSpot : places.planSpot) : places.daySpot, deepSpot: places.deepSpot,
        resting: inWorkout && model.restEnds != nil, turns: inWorkout,
        levels: showsWeek ? muscles.levels(chosenGroup) : nil, yaw: showsWeek ? (isTurned ? .pi + 0.3 : 0.3) : nil
      )
      .opacity(model.isSearching ? 0 : 1)
      .animation(moving(.easeOut(duration: 0.3)), value: model.isSearching)
      LandscapeView(stage: model.stage, part: .front)
      GymHillLabels(layout: land, labels: labels, y: model.mode == .plan ? places.planHorizon - 17 : land.horizon - 17)
        .opacity(inWorkout || isSummary || model.isListing ? 0 : 1)
        .animation(moving(.easeOut(duration: 0.35)), value: model.mode)
        .animation(moving(.easeOut(duration: 0.35)), value: model.isListing)
      PhoneGymHero(stage: model.stage, places: places) { ink in hero(places, ink: ink) }
      if model.mode == .plan {
        planSheet(places, bottom: bottom)
          .transition(.opacity.combined(with: .offset(y: 50)).animation(moving(SerenityLook.Motion.ease(0.62))))
      } else {
        sheet(places, bottom: bottom)
          .offset(y: land.horizon + (inWorkout ? places.size.height : 0))
          .animation(moving(SerenityLook.Motion.sheet), value: inWorkout)
          .accessibilityHidden(inWorkout)
      }
      if inWorkout, let workout = training {
        workoutControls(workout)
          .padding(.horizontal, 20)
          .padding(.bottom, max(bottom, 20) + 8)
          .frame(width: places.size.width, height: places.size.height, alignment: .bottom)
          .transition(.opacity.combined(with: .offset(y: 24)))
      }
    }
    .frame(width: places.size.width, height: places.size.height, alignment: .topLeading)
    .clipped()
    .animation(moving(SerenityLook.Motion.ease(0.6)), value: inWorkout)
    .onChange(of: land, initial: true) { _, land in
      model.stage.place(land, theme: LandscapeTheme(dark: scheme == .dark))
      draw(places, over: 0.01)
    }
    .onChange(of: scheme) { _, scheme in model.stage.place(land, theme: LandscapeTheme(dark: scheme == .dark)) }
    .onChange(of: reduceMotion, initial: true) { _, calm in model.stage.reduceMotion = calm }
    .onChange(of: hill) { _, _ in draw(places, over: 1) }
    .onChange(of: model.peeked) { _, _ in draw(places, over: 1) }
    .task(id: "\(showsWeek)\(chosenGroup?.rawValue ?? "")") { await turnWeek() }
    .task {
      guard !hasOpened else { return }
      hasOpened = true
      begin()
    }
  }

  /// This week's muscles stand in the landscape instead of today's exercise.
  private var showsWeek: Bool { model.mode == .page && model.face == .week }
  private var muscles: MuscleWeek { MuscleWeek(workouts: past, today: day) }
  private var chosenGroup: MuscleGroup? { model.openID.flatMap(MuscleGroup.init(rawValue:)) }

  /// The body stands still, and shows its other side now and then.
  private func turnWeek() async {
    isTurned = chosenGroup?.isBehind ?? false
    guard showsWeek, chosenGroup == nil, !reduceMotion else { return }
    while !Task.isCancelled {
      try? await Task.sleep(for: .seconds(6))
      if !Task.isCancelled { isTurned.toggle() }
    }
  }

  var isTraining: Bool { if case .workout = model.mode { return true } else { return false } }

  /// Everything the hill stands for, so it is drawn again only when that changes.
  enum Hill: Equatable {
    case past([Double])
    case sets([Double], planned: Int, top: Double, last: Int?, deep: Bool)
    case heart(WatchHeartTrace)
    case muscles([MuscleGroup: Int], chosen: MuscleGroup?, listing: Bool)
  }

  var hill: Hill {
    switch model.mode {
    case .plan:
      let sets = GymPlan.sets((model.plan?.sessions ?? []).flatMap(\.exercises).map { ($0.libraryId, $0.sets) })
      return .muscles(sets, chosen: GymPlan.group(shownExercise?.libraryId), listing: model.isListing)
    case .workout(let id), .summary(let id):
      guard let workout = appState.workouts.first(where: { $0.id == id }) else { return .sets([], planned: 1, top: 0, last: nil, deep: isTraining) }
      if isSummary, let trace = health.numbers(for: workout)?.trace { return .heart(trace) }
      let sets = workout.log.exercises.flatMap(\.sets).map(\.weight)
      let top = max(sets.max() ?? 0, isSummary ? 0 : workout.log.exercises.compactMap(\.targetWeight).max() ?? 0)
      var last: Int?, count = 0
      for exercise in workout.log.exercises {
        count += exercise.sets.count
        if !exercise.sets.isEmpty, exercise.id == model.lastLogged || model.lastLogged == nil { last = count - 1 }
      }
      return .sets(sets, planned: isSummary ? sets.count : workout.plannedSetCount, top: top, last: last, deep: isTraining)
    case .page:
      return .past(shownPast.map(GymPlan.kilos))
    }
  }

  /// The workouts on the hill, oldest first.
  var shownPast: [WorkoutEntity] { Array(past.filter { $0.hasSets || $0.log.watch != nil }.prefix(14).reversed()) }

  /// While exercises are added the hill stays low, so the body stands before it down to its feet.
  private static let lowHill = 0.36

  private func draw(_ places: GymPlaces, over seconds: Double) {
    let stage = model.stage, land = places.land, now = Date()
    let hour = Calendar.current.dateComponents([.hour, .minute], from: now)
    stage.change { state in
      state.hour = Double(hour.hour ?? 12) + Double(hour.minute ?? 0) / 60
      state.sun = 0
      state.showsBarsBelow = true
      state.deepGlow = land.u(places.size.width / 2)
    }
    let isPlan = model.mode == .plan
    let spot = isPlan ? (model.isListing ? places.listSpot : places.planSpot) : places.daySpot
    let lift = isPlan ? land.horizon - (model.isListing ? places.listHorizon : places.planHorizon) : 0
    seconds < 0.1 ? stage.change { $0.lift = lift; $0.glow = land.u(spot.x) } : stage.settle(lift: lift, glow: land.u(spot.x))
    let isDeep = isTraining
    if isDeep != (stage.state.night > 0.5) || (stage.isMoving && !isDeep && stage.state.depth > 0) { stage.focus(isDeep) }

    switch hill {
    case .past(let kilos):
      let count = kilos.count, at = model.peeked ?? count - 1
      stage.setHill(over: seconds) { GymPlan.history(kilos, at: $0) }
      let place = GymPlan.place(at, of: count), half = min(0.44 / (Double(max(count, 1)) + 0.4), 0.05)
      stage.point(count == 0 ? nil : place, warm: count == 0 ? nil : max(0, GymPlan.place(max(0, count - 3), of: count) + half) ... 1, over: seconds < 0.1 ? 0.01 : 0.3)
      stage.light(model.peeked == nil ? nil : place - half ... place + half)
    case .sets(let weights, let planned, let top, let last, _):
      stage.light(nil)
      stage.setHill(over: min(seconds, 0.9)) { GymPlan.sets(weights, planned: planned, top: top, at: $0) }
      let place = last.map { GymPlan.place($0, of: max(planned, weights.count)) }
      stage.point(place, warm: weights.isEmpty ? nil : 0 ... GymPlan.place(weights.count - 1, of: max(planned, weights.count)) + 0.32 / (Double(max(planned, weights.count)) + 0.4), over: min(seconds, 0.7))
    case .heart(let trace):
      stage.light(nil)
      stage.setHill(over: seconds) { GymPlan.heart(trace, at: $0) }
      stage.point(0.985, warm: 0 ... 1)
    case .muscles(let sets, let chosen, let listing):
      stage.light(nil)
      stage.setHill(over: min(seconds, 0.9)) { GymPlan.muscles(sets, at: $0) * (listing ? Self.lowHill : 1) }
      let place = chosen.flatMap(MuscleGroup.allCases.firstIndex(of:)).map(GymPlan.place(muscle:))
      stage.point(place, warm: place.map { $0 - 0.083 ... $0 + 0.083 })
    }
  }

  private var labels: [(place: Double, text: String)] {
    if model.mode == .plan { return MuscleGroup.allCases.enumerated().map { (GymPlan.place(muscle: $0.offset), $0.element.rawValue) } }
    let shown = shownPast, step = max(1, Int((Double(shown.count) / 5).rounded(.up)))
    var month: Int?
    return stride(from: 0, to: shown.count, by: step).compactMap { i in
      guard let date = GoalReports.date(fromDayKey: shown[i].day) else { return nil }
      let here = Calendar.current.component(.month, from: date)
      defer { month = here }
      return (GymPlan.place(i, of: shown.count), here == month ? date.formatted(.dateTime.day()) : "\(Calendar.current.component(.day, from: date)) \(date.formatted(.dateTime.month(.abbreviated)))")
    }
  }

  // MARK: The body

  /// The exercise the body does now.
  var shownExercise: (libraryId: String?, name: String)? {
    switch model.mode {
    case .plan:
      if let picked = model.previewed { return (picked.libraryId, picked.name) }
      return model.plan?.exercise.map { ($0.libraryId, $0.name) }
    case .workout: return currentExercise.map { ($0.libraryId, $0.name) }
    case .summary: return summed?.log.exercises.first { !$0.sets.isEmpty }.map { ($0.libraryId, $0.name) }
    case .page:
      let list = session?.exercises ?? []
      return (list.first { $0.id == model.openID } ?? list.first).map { ($0.libraryId, $0.name) } ?? ("0122", "Squat")
    }
  }

  private var shownMovement: String? { MovementLibrary.shared.entry(libraryId: shownExercise?.libraryId)?.id }

  private var shownWeight: Double? {
    switch model.mode {
    case .plan:
      if let picked = model.previewed { return model.plan?.planned(WorkoutExerciseKey(libraryId: picked.libraryId, name: picked.name))?.weight ?? GymPlan.lastWeight(WorkoutExerciseKey(libraryId: picked.libraryId, name: picked.name), before: day, in: appState.workouts) }
      return model.plan?.exercise.flatMap { $0.weight ?? GymPlan.lastWeight($0.key, before: day, in: appState.workouts) }
    case .workout: return model.draft.weight
    case .summary: return summed?.log.exercises.first { !$0.sets.isEmpty }?.heaviestSet?.weight
    case .page:
      let list = session?.exercises ?? []
      return (list.first { $0.id == model.openID } ?? list.first).flatMap(weight)
    }
  }

  func weight(_ exercise: PlannedExercise) -> Double? { model.weights[exercise.id] ?? GymPlan.weight(exercise, before: day, in: appState.workouts) }

  // MARK: Above the list

  @ViewBuilder
  private func hero(_ places: GymPlaces, ink: Color) -> some View {
    let isPage = model.mode == .page
    Color.clear
      .frame(width: places.size.width, height: places.land.horizon)
      .contentShape(Rectangle())
      .gesture(scrub(places.land), including: isPage && !shownPast.isEmpty ? .all : .none)
      .allowsHitTesting(isPage)
      .accessibilityHidden(true)
    topBar(ink).padding(.leading, 24).padding(.trailing, 16).frame(width: places.size.width, height: 44).offset(y: places.bar)
    if model.mode == .plan {
      if model.isListing, let exercise = shownExercise {
        VStack(alignment: .leading, spacing: 8) {
          Text(exercise.name).look(SerenityLook.TextStyle(size: 27, weight: .light, tracking: -0.032, scalesWith: .title2, growth: 1.25)).lineLimit(3)
          if let tip = GymPlan.tip(exercise.libraryId) { Text(tip).look(SerenityLook.TextStyle(size: 15, scalesWith: .subheadline, growth: 1.2)).opacity(0.8).lineLimit(places.k < 0.8 ? 2 : 3) }
        }
        .minimumScaleFactor(0.8)
        .frame(width: places.size.width * 0.41, alignment: .leading)
        .frame(maxHeight: places.listTop - places.bar - 56, alignment: .topLeading)
        .offset(x: 24, y: places.bar + 56)
        .opacity(model.isSearching ? 0 : 1)
        .allowsHitTesting(false)
        .id(exercise.name)
        .transition(.opacity.combined(with: .offset(y: 8)))
        .animation(moving(SerenityLook.Motion.ease(0.42)), value: exercise.name)
      }
    } else {
      VStack(alignment: .leading, spacing: 7) {
        Group {
          if isTraining {
            workoutFigure
          } else {
            // Three digits have to stay clear of the body beside them.
            LandscapeFigure(figure).fixedSize().scaleEffect(figure.reduce(0) { $0 + $1.number.count } > 2 && figure.first?.unit != "t" ? 0.78 : 1, anchor: .bottomLeading)
          }
        }
        .frame(height: places.figure)
        Text(line).look(PhoneText.figureLine).opacity(0.84).lineLimit(isTraining ? 2 : 3).multilineTextAlignment(.leading)
          .frame(maxWidth: isTraining ? places.size.width - 48 : places.size.width - 111 - 138 * places.k - 20, alignment: .leading)
          .fixedSize(horizontal: false, vertical: true)
        if isTraining { setMarks.padding(.top, 7) }
      }
      .padding(.leading, 24)
      .offset(y: places.words)
      .animation(moving(SerenityLook.Motion.swapIn), value: model.peeked)
    }
  }

  private func topBar(_ ink: Color) -> some View {
    HStack(spacing: 0) {
      switch model.mode {
      case .page, .summary:
        if isSummary {
          Text(routine?.title ?? "Workout").look(PhoneText.date).opacity(0.8).lineLimit(1)
        } else {
          back(close == nil ? "Routines" : closeName) { if let close { close() } else { dismiss() } }
        }
        Spacer(minLength: 8)
        if !isSummary {
          pill("Edit plan", ink) { edit() }.padding(.trailing, 4)
          if close == nil {
            icon(.find, "Search") { pages.open(.search) }
            icon(.menu, "More: goals, stand-up, review, settings") { pages.open(.menu) }
          }
        }
      case .workout:
        back("Hide") { leaveWorkout() }
        Spacer()
        icon(.menu, "This workout: exercises, swap, add, how to") { showsWorkoutList = true }
      case .plan:
        if model.isListing {
          Text(listTitle).look(PhoneText.date).opacity(0.8).lineLimit(1)
          Spacer(minLength: 8)
          pill(model.swapping == nil ? "Done" : "Cancel", ink) { closeList() }
        } else {
          back("Cancel") { cancelPlan() }
          Spacer()
        }
      }
    }
  }

  private func back(_ name: String, _ action: @escaping () -> Void) -> some View {
    Button(action: action) {
      HStack(spacing: 2) {
        SerenityIconView(.back)
        Text(name).look(PhoneText.date).lineLimit(1)
      }
      .opacity(0.85)
      .frame(minHeight: 44)
      .contentShape(Rectangle())
    }
    .buttonStyle(.plain)
    .padding(.leading, -9)
  }

  private func pill(_ name: String, _ ink: Color, _ action: @escaping () -> Void) -> some View {
    Button(action: action) {
      Text(name).look(PhoneText.button).lineLimit(1).padding(.horizontal, 15).frame(minHeight: 36).background(ink.opacity(0.13), in: Capsule()).frame(minHeight: 44).contentShape(Rectangle())
    }
    .buttonStyle(.plain)
  }

  private func icon(_ icon: SerenityIcon, _ name: String, _ action: @escaping () -> Void) -> some View {
    Button(action: action) { SerenityIconView(icon).frame(width: 44, height: 44).contentShape(Rectangle()) }.buttonStyle(.plain).accessibilityLabel(name)
  }

  private func scrub(_ land: LandscapeLayout) -> some Gesture {
    DragGesture(minimumDistance: 6)
      .onChanged { drag in
        let count = shownPast.count, at = Int((land.u(drag.location.x) * (Double(count) + 0.4) - 0.7).rounded()), next = min(max(at, 0), count - 1)
        if next != model.peeked { PhoneHaptics.selection(); model.peeked = next }
      }
      .onEnded { _ in model.peeked = nil }
  }

  private func minutes(_ minutes: Int) -> [LandscapeFigure.Piece] { [.init(number: "\(minutes)", unit: "min")] }

  private var figure: [LandscapeFigure.Piece] {
    if let i = model.peeked, shownPast.indices.contains(i) {
      let workout = shownPast[i], lifted = GymPlan.lifted(GymPlan.kilos(workout))
      return workout.hasSets ? [.init(number: lifted.number, unit: lifted.unit)] : minutes(GymPlan.minutes(of: workout) ?? 0)
    }
    if let workout = summed ?? (today.flatMap { $0.isFinished || ($0.log.watch != nil && !$0.hasSets) ? $0 : nil }) {
      if let minutes = GymPlan.minutes(of: workout) ?? sinceStart(workout) { return self.minutes(minutes) }
      return [.init(number: "\(workout.loggedSetCount)", unit: workout.loggedSetCount == 1 ? "set" : "sets")]
    }
    guard let session, !session.exercises.isEmpty else { return [.init(number: "0", unit: "moves")] }
    return minutes(GymPlan.minutes(session, workouts: past))
  }

  private func sinceStart(_ workout: WorkoutEntity) -> Int? {
    guard let start = workout.startedAt else { return nil }
    return max(1, Int(((workout.endedAt ?? workout.updatedAt).timeIntervalSince(start) / 60).rounded()))
  }

  private var line: String {
    if isTraining { return workoutLine }
    if let i = model.peeked, shownPast.indices.contains(i) {
      let workout = shownPast[i], day = WorkoutFormat.day(workout.day, today: day)
      return [workout.sessionName ?? "Workout", day, workout.hasSets ? GymPlan.minutes(of: workout).map { "\($0) min" } : nil].compactMap { $0 }.joined(separator: ", ")
    }
    if let workout = summed {
      let name = workout.sessionName ?? "Workout"
      return health.numbers(for: workout)?.trace != nil ? "\(name), and how it felt" : "\(name), set by set"
    }
    if let workout = today, workout.isFinished || workout.log.watch != nil, !(workout.hasSets && !workout.isFinished) { return "\(workout.sessionName ?? routine?.title ?? "Workout") is done. Rest well." }
    if let workout = today, workout.hasSets { return "\(workout.sessionName ?? "Workout"), \(workout.loggedSetCount) of \(workout.plannedSetCount) sets done" }
    guard let session, !session.exercises.isEmpty else { return "Nothing planned yet" }
    return "\(session.name) \(when)"
  }

  /// Never an hour: a routine only knows its part of the day.
  private var when: String {
    switch routine?.timeOfDay {
    case .morning: "this morning"
    case .afternoon: "this afternoon"
    case .evening: "this evening"
    default: "today"
    }
  }

  // MARK: The list

  private func sheet(_ places: GymPlaces, bottom: CGFloat) -> some View {
    ScrollViewReader { scroll in
      ScrollView {
        VStack(alignment: .leading, spacing: 14) {
          if let workout = summed {
            summary(workout)
          } else {
            PhoneTiles(tiles: tiles, selected: model.face.rawValue) { id in choose(PhoneGymModel.Face(rawValue: id) ?? .now) }
            Group {
              switch model.face {
              case .now: nowFace
              case .week: weekFace
              case .lift: liftFace
              case .past: pastFace
              }
            }
            .transition(.opacity)
          }
        }
        .padding(.horizontal, 16)
        .padding(.top, 16)
        .padding(.bottom, 12)
      }
      .safeAreaInset(edge: .bottom, spacing: 0) { Color.clear.frame(height: close == nil ? max(118, bottom + 12) : bottom + 12) }
      .scrollIndicators(.hidden)
      .refreshable { await appState.refreshCoreWorkflowData() }
      .onChange(of: model.openID) { _, id in
        guard let id else { return }
        Task {
          try? await Task.sleep(for: .milliseconds(reduceMotion ? 0 : 300))
          // One taller than the room there is starts at its name.
          withAnimation(moving(SerenityLook.Motion.row)) { scroll.scrollTo(id, anchor: places.size.height - places.land.horizon < 480 ? .top : nil) }
        }
      }
    }
    .overlay(alignment: .bottom) {
      if close == nil {
        LinearGradient(stops: [.init(color: PhoneLook.background.opacity(0), location: 0), .init(color: PhoneLook.background, location: 0.62)], startPoint: .top, endPoint: .bottom).frame(height: 136).allowsHitTesting(false)
      }
    }
    .frame(height: places.size.height - places.land.horizon)
    .background(PhoneLook.background)
    .clipShape(UnevenRoundedRectangle(topLeadingRadius: 30, topTrailingRadius: 30, style: .circular))
  }

  private func choose(_ face: PhoneGymModel.Face) {
    withAnimation(moving(SerenityLook.Motion.swapIn)) {
      model.openID = nil
      model.peeked = nil
      model.face = face
    }
  }

  private var tiles: [PhoneTile] {
    let count = session?.exercises.count ?? 0, week = weekCount
    // The lift of this session that has grown most, before any other.
    let here = Set((session?.exercises ?? []).map(\.key)), rows = lifts, mine = rows.filter { here.contains($0.key) }
    let lift = (mine.isEmpty ? rows : mine).max { ($0.change ?? 0) < ($1.change ?? 0) }, change = lift?.change ?? 0
    return [
      PhoneTile(id: "now", number: "\(count)", unit: count == 1 ? "move" : "moves", name: count == 0 ? "No plan" : session?.name ?? ""),
      PhoneTile(id: "week", number: "\(week.done)", unit: "of \(week.target)", name: "This week"),
      PhoneTile(id: "lift", number: change > 0 ? "+\(WorkoutFormat.weight(change))" : lift.map { WorkoutFormat.weight($0.heaviest.weight) } ?? "0", unit: "kg", name: lift.map { GymPlan.shortName($0.name) } ?? "Progress"),
      PhoneTile(id: "past", number: "\(past.count)", name: past.count == 1 ? "Workout" : "Workouts"),
    ]
  }

  private var summary: RoutineSummary? { appState.routineSummaries().first { $0.routine.id == routineId } }

  private var weekCount: (done: Int, target: Int) {
    if let progress = summary?.weekProgress { return progress }
    let done = week.filter { !$0.bar.isBeforeThisWeek && $0.bar.mark == .done }.count
    if case .weekdays(let days) = routine?.schedule { return (done, days.count) }
    return (done, 7)
  }

  private var lifts: [WorkoutProgress.LiftRow] { WorkoutProgress.lifts(workouts: past, today: day) }

  // MARK: Tonight

  private var nowFace: some View {
    VStack(alignment: .leading, spacing: 0) {
      if let workout = today, workout.isFinished || (!workout.hasSets && workout.log.watch != nil) {
        done(workout)
      } else if let session, !session.exercises.isEmpty {
        ForEach(Array(session.exercises.enumerated()), id: \.element.id) { i, exercise in planRow(exercise, at: i, in: session).id(exercise.id) }
        otherSessions(session).padding(.top, 14)
      } else {
        empty
      }
      lastTime
      watchRow
    }
  }

  private func planRow(_ exercise: PlannedExercise, at i: Int, in session: WorkoutSession) -> some View {
    let isOpen = model.openID == exercise.id, logged = today?.log.exercises.first { $0.plannedId == exercise.id }
    let isDone = logged.map { $0.isComplete } ?? false, firstOpen = session.exercises.first { planned in !(today?.log.exercises.first { $0.plannedId == planned.id }?.isComplete ?? false) }?.id
    var shown = exercise
    shown.weight = weight(exercise)
    return PhoneRow(
      time: "\(exercise.sets) × \(exercise.reps)", title: exercise.name,
      note: logged.flatMap { $0.sets.isEmpty ? nil : WorkoutFormat.sets($0.sets) } ?? [logged?.swappedFromName.map { "Instead of \($0)" }, GymPlan.note(shown, before: day, in: appState.workouts)].compactMap { $0 }.joined(separator: ", "),
      isNow: exercise.id == firstOpen, isDone: isDone, isOpen: isOpen, isFirst: i == 0, isLast: i == session.exercises.count - 1,
      start: exercise.id == firstOpen ? (today?.hasSets == true ? "Resume" : "Start", { startWorkout(session, at: exercise.id) }) : nil,
      toggle: { withAnimation(moving(SerenityLook.Motion.row)) { model.openID = isOpen ? nil : exercise.id } }
    ) {
      if let text = GymPlan.about(exercise.libraryId) { Text(text).look(PhoneText.note).foregroundStyle(PhoneLook.dim).fixedSize(horizontal: false, vertical: true) }
      if GymPlan.takesWeight(exercise.libraryId) {
        if let plates = GymPlan.plates(exercise.libraryId, kg: shown.weight) { Text(plates).look(PhoneText.note).foregroundStyle(PhoneLook.dim).contentTransition(.opacity) }
        PhoneStepper(less: "Less weight", more: "More weight", step: { step(exercise, by: $0) }) {
          if let kg = shown.weight, kg > 0 { GymNumber(number: WorkoutFormat.weight(kg), unit: "kg") } else { Text("Set a weight").look(PhoneText.note).frame(minWidth: 104) }
        }
          .foregroundStyle(PhoneLook.ink)
      }
    } actions: {
      Button("Start here") { startWorkout(session, at: exercise.id) }.buttonStyle(PhoneGoStyle())
      if logged?.sets.isEmpty != false { Button("Swap") { swapping = exercise }.buttonStyle(PhoneGoStyle(quiet: true)) }
      Button("How to") { detail = GymDetailTarget(libraryId: exercise.libraryId, name: exercise.name, kg: shown.weight) }.buttonStyle(PhoneGoStyle(quiet: true))
    }
  }

  private func swap(_ exercise: PlannedExercise, for picked: PickedExercise) {
    guard let routineId, let session else { return }
    let planned = routine?.plan?.session(id: session.id)?.exercises.first { $0.id == exercise.id }, isBack = planned?.isSameExercise(libraryId: picked.libraryId, name: picked.name) == true
    model.weights[exercise.id] = nil
    Task {
      await appState.undoable(isBack ? "\(picked.name), as planned" : "\(picked.name), just for today", [.routine(routineId)]) {
        await appState.swapToday(exercise.id, for: picked, routineId: routineId, sessionId: session.id)
      }
    }
  }

  private func step(_ exercise: PlannedExercise, by way: Int) {
    guard let routineId, let session else { return }
    withAnimation(moving(.easeOut(duration: 0.2))) { model.weights[exercise.id] = max(0, (weight(exercise) ?? 0) + Double(way) * exercise.weightStep) }
    saving?.cancel()
    saving = Task {
      try? await Task.sleep(for: .milliseconds(450))
      guard !Task.isCancelled else { return }
      await saveWeights(routineId, session.id)
    }
  }

  private func saveWeights(_ routineId: String, _ sessionId: String) async {
    let weights = model.weights
    guard !weights.isEmpty else { return }
    await appState.setWeights(weights, routineId: routineId, sessionId: sessionId)
    model.weights = model.weights.filter { weights[$0.key] != $0.value }
  }

  @ViewBuilder
  private func otherSessions(_ session: WorkoutSession) -> some View {
    let others = (routine?.plan?.sessions ?? []).filter { $0.id != session.id }
    if today?.hasSets != true {
      VStack(alignment: .leading, spacing: 2) {
        Text("Something else today").look(PhoneText.note).foregroundStyle(PhoneLook.dim).padding(.leading, 8)
        PhoneChoices(choices: others.map { ($0.name, Optional($0.id)) } + [("No plan, add as you go", nil)], selected: Optional("none"), edge: 16) { id in
          startWorkout(others.first { $0.id == id }, at: nil)
        }
      }
      .padding(.bottom, 12)
    }
  }

  private var empty: some View {
    VStack(spacing: 14) {
      Text("Put your exercises in once.\nEach time you come here, the next session is ready.").look(PhoneText.note).foregroundStyle(PhoneLook.dim).multilineTextAlignment(.center)
      Button("Make a plan") { edit() }.buttonStyle(PhoneGoStyle(wide: true))
      Button("Start without a plan") { startWorkout(nil, at: nil) }.buttonStyle(PhoneGoStyle(quiet: true, wide: true))
    }
    .padding(.vertical, 18)
    .padding(.horizontal, 8)
    .frame(maxWidth: .infinity)
  }

  private func done(_ workout: WorkoutEntity) -> some View {
    let kilos = GymPlan.kilos(workout), lifted = GymPlan.lifted(kilos)
    let before = past.filter { $0.id != workout.id && $0.sessionId == workout.sessionId }.map(GymPlan.kilos).max() ?? 0
    return VStack(alignment: .leading, spacing: 0) {
      Text(kilos > 0 ? "Done today. \(lifted.number) \(lifted.unit == "t" ? "tonnes" : "kg")\(before > 0 && kilos > before ? ", your most on \((workout.sessionName ?? "this").lowercased())" : "")." : "Done today.")
        .look(PhoneText.note).foregroundStyle(PhoneLook.dim).frame(maxWidth: .infinity).padding(.vertical, 16)
      ForEach(workout.log.exercises.filter { !$0.sets.isEmpty }) { exercise in exerciseRow(exercise, in: workout) }
      if workout.hasSets { Button("Carry on with it") { open(workout) }.buttonStyle(PhoneGoStyle(quiet: true)) }
    }
  }

  @ViewBuilder
  private var lastTime: some View {
    if let last = past.first(where: { $0.day < day && $0.hasSets && $0.sessionId == session?.id }) {
      let lifted = GymPlan.lifted(GymPlan.kilos(last))
      PhoneFaceRow(title: "Last time on \((session?.name ?? "this").lowercased())", note: factLine(last), open: { showPast(last) }) { if GymPlan.kilos(last) > 0 { GymRowNumber(number: lifted.number, unit: lifted.unit) } } picture: { EmptyView() }
        .overlay(alignment: .top) { PhoneLook.hairline.frame(height: 1) }
        .padding(.top, 10)
    }
  }

  private var watchRow: some View {
    PhoneFaceRow(title: "Apple Watch", note: "Ticks \(routine?.title ?? "it") by itself and brings your heart rate", isLast: true, open: { showsWatch = true }) {
      Text(health.connected ? "Connected" : "Not connected").look(PhoneText.detail).foregroundStyle(PhoneLook.dim)
    } picture: { EmptyView() }
  }

  /// "Sat 19 Dec, 56 min, 122 bpm"
  private func factLine(_ workout: WorkoutEntity) -> String {
    let day = WorkoutFormat.day(workout.day, today: day)
    return [day.prefix(1).uppercased() + day.dropFirst(), GymPlan.minutes(of: workout).map { "\($0) min" }, health.numbers(for: workout)?.averageHeartRate.map { "\(Int($0.rounded())) bpm" }].compactMap { $0 }.joined(separator: ", ")
  }

  private func showPast(_ workout: WorkoutEntity) {
    choose(.past)
    withAnimation(moving(SerenityLook.Motion.row)) { model.openID = workout.id }
    model.peeked = shownPast.firstIndex { $0.id == workout.id }
  }

  // MARK: This week

  private struct DayCircle: Identifiable {
    let id: Int
    let letter: String
    let bar: RoutineSummary.Bar
    let session: String?
  }

  /// The last seven days; those before this week are fainter.
  private var week: [DayCircle] {
    let bars = summary?.bars ?? []
    guard let last = GoalReports.date(fromDayKey: day) else { return [] }
    return bars.enumerated().compactMap { i, bar in
      guard let date = Calendar.current.date(byAdding: .day, value: i - bars.count + 1, to: last) else { return nil }
      let key = RoutineDay.key(for: date), next = bar.isToday && bar.mark != .done ? session?.name : nil
      return DayCircle(id: i, letter: date.formatted(.dateTime.weekday(.narrow)), bar: bar, session: past.first { $0.day == key }?.sessionName ?? next)
    }
  }

  private var weekFace: some View {
    let plan = GymPlan.sets((routine?.plan?.sessions ?? []).flatMap(\.exercises).map { ($0.libraryId, $0.sets) })
    let start = WorkoutProgress.weekStart(of: day), worked = muscles
    let done = GymPlan.sets(past.filter { WorkoutProgress.weekStart(of: $0.day) == start }.flatMap(\.log.exercises).map { ($0.libraryId, $0.sets.count) })
    let tonight = Set((session?.exercises ?? []).compactMap { GymPlan.group($0.libraryId) }), isDone = today?.isFinished == true
    let groups = MuscleGroup.allCases.filter { (plan[$0] ?? 0) > 0 || (done[$0] ?? 0) > 0 }
    return VStack(alignment: .leading, spacing: 0) {
      HStack(alignment: .top, spacing: 4) {
        ForEach(week) { day in
          VStack(spacing: 0) {
            Text(day.letter).look(PhoneText.tileName).foregroundStyle(PhoneLook.dim)
            Circle().fill(day.bar.mark == .done ? PhoneLook.ink : .clear)
              .overlay(Circle().strokeBorder(day.bar.mark == .done ? PhoneLook.ink : day.bar.isToday ? PhoneLook.sun : PhoneLook.hairline, lineWidth: day.bar.isToday && day.bar.mark != .done ? 2 : 1.4))
              .frame(width: 34, height: 34).padding(.top, 7).padding(.bottom, 6)
            Text(day.session ?? " ").look(PhoneText.tileName).foregroundStyle(PhoneLook.ink).lineLimit(1).minimumScaleFactor(0.65)
          }
          .frame(maxWidth: .infinity)
          .opacity(day.bar.isBeforeThisWeek ? RoutineSummary.Bar.faint : 1)
        }
      }
      .padding(.top, 8)
      .padding(.bottom, 14)
      .accessibilityElement(children: .ignore)
      .accessibilityLabel("Done on \(week.filter { !$0.bar.isBeforeThisWeek && $0.bar.mark == .done }.count) days this week")
      ForEach(groups) { group in
        let have = done[group] ?? 0, want = plan[group] ?? 0
        let isOpen = chosenGroup == group
        PhoneFaceRow(title: group.rawValue, note: have >= want ? "Enough for the week" : !isDone && tonight.contains(group) && have == 0 ? "Next" : want - have == 1 ? "One set to go" : "\(want - have) sets to go", isLast: group == groups.last, open: { withAnimation(moving(SerenityLook.Motion.row)) { model.openID = isOpen ? nil : group.rawValue } }) {
          GymRowNumber(number: "\(have)", unit: want > 0 ? "of \(want) sets" : "sets")
        } picture: {
          GymBar(share: want > 0 ? Double(have) / Double(want) : 1)
          if isOpen, group.areas.count > 1 { Text(worked.detail(group) ?? "Nothing yet this week.").look(PhoneText.note).foregroundStyle(PhoneLook.dim).fixedSize(horizontal: false, vertical: true).padding(.top, 2).transition(.opacity) }
        }
      }
      if groups.isEmpty { quiet("The sets for each muscle show here once there is a plan.") }
      if worked.unknown > 0 { Text(worked.unknown == 1 ? "One set of your own exercises is not counted." : "\(worked.unknown) sets of your own exercises are not counted.").look(PhoneText.detail).foregroundStyle(PhoneLook.dim).padding(.horizontal, 8).padding(.top, 14) }
    }
  }

  func quiet(_ text: String) -> some View {
    Text(text).look(PhoneText.note).foregroundStyle(PhoneLook.dim).multilineTextAlignment(.center).frame(maxWidth: .infinity).padding(.vertical, 32).padding(.horizontal, 24)
  }

  // MARK: Progress

  private var liftFace: some View {
    let rows = lifts
    return VStack(alignment: .leading, spacing: 0) {
      ForEach(rows, id: \.key) { row in
        let points = WorkoutProgress.weekly(row.key, workouts: past, today: day).compactMap(\.weight)
        PhoneFaceRow(title: row.name, note: note(row), isLast: row.key == rows.last?.key, open: { detail = GymDetailTarget(key: row.key, name: row.name, kg: row.heaviest.weight) }) {
          if points.count > 1 { GymSpark(values: points) }
          GymRowNumber(number: WorkoutFormat.weight(row.heaviest.weight), unit: "kg")
        } picture: { EmptyView() }
      }
      if rows.isEmpty { quiet("Your lifts show here, week by week, once you have logged a weight.") }
    }
  }

  private func note(_ row: WorkoutProgress.LiftRow) -> String {
    if let change = row.change, change != 0 { return "\(change > 0 ? "Up" : "Down") \(WorkoutFormat.weight(abs(change))) kg in 12 weeks" }
    return row.flatWeeks > 1 ? "Steady for \(row.flatWeeks) weeks" : "Best set, \(row.heaviest.reps) reps"
  }

  // MARK: Workouts

  private var pastFace: some View {
    VStack(alignment: .leading, spacing: 0) {
      ForEach(past) { workout in
        let isOpen = model.openID == workout.id, lifted = GymPlan.lifted(GymPlan.kilos(workout))
        VStack(alignment: .leading, spacing: 0) {
          PhoneFaceRow(title: workout.sessionName ?? "Workout", note: factLine(workout), isLast: isOpen || workout.id == past.last?.id, open: {
            withAnimation(moving(SerenityLook.Motion.row)) { model.openID = isOpen ? nil : workout.id }
            model.peeked = isOpen ? nil : shownPast.firstIndex { $0.id == workout.id }
          }) {
            if GymPlan.kilos(workout) > 0 { GymRowNumber(number: lifted.number, unit: lifted.unit) }
          } picture: { EmptyView() }
          if isOpen { pastDetail(workout) }
        }
        .id(workout.id)
        .padding(.horizontal, isOpen ? 6 : 0)
        .modifier(PhoneOpenCard(isOpen: isOpen))
      }
      if past.isEmpty { quiet("Workouts you log show up here.") }
      Button("Add a past workout") {
        guard let routineId else { return }
        correcting = appState.correction(routineId: routineId, day: freeDay, sessionId: session?.id)
      }
      .buttonStyle(PhoneGoStyle(quiet: true, wide: true))
      .frame(maxWidth: .infinity)
      .padding(.top, 8)
    }
  }

  /// The last day before today without a workout.
  private var freeDay: String {
    let taken = Set(past.map(\.day)), today = GoalReports.date(fromDayKey: day) ?? Date()
    return (1...60).lazy.compactMap { Calendar.current.date(byAdding: .day, value: -$0, to: today) }.map { RoutineDay.key(for: $0) }.first { !taken.contains($0) } ?? day
  }

  private func pastDetail(_ workout: WorkoutEntity) -> some View {
    VStack(alignment: .leading, spacing: 6) {
      ForEach(workout.log.exercises.filter { !$0.sets.isEmpty }) { exercise in
        HStack(alignment: .firstTextBaseline) {
          Text(exercise.name).look(PhoneText.note).foregroundStyle(PhoneLook.ink)
          Spacer(minLength: 12)
          Text(WorkoutFormat.sets(exercise.sets)).look(PhoneText.detail).foregroundStyle(PhoneLook.dim).multilineTextAlignment(.trailing)
        }
      }
      if let numbers = health.numbers(for: workout) { GymHeart(numbers: numbers, showsLine: true).padding(.top, 6) }
      HStack(spacing: 0) {
        if workout.day == day { Button("Carry on") { open(workout) }.buttonStyle(PhoneGoStyle()) }
        Button("Correct") { correcting = WorkoutCorrection(workout) }.buttonStyle(PhoneGoStyle(quiet: workout.day == day))
        Spacer()
        Button("Delete") { remove(workout) }.buttonStyle(PhoneGoStyle(quiet: true)).accessibilityHint("The day's tick stays")
      }
    }
    .padding(.horizontal, 8)
    .padding(.bottom, 10)
  }

  private func remove(_ workout: WorkoutEntity) {
    model.openID = nil
    model.peeked = nil
    Task { await appState.undoable("Workout deleted", [.routine(workout.routineId)]) { await appState.deleteWorkout(id: workout.id) } }
  }

  // MARK: Beginning

  private func begin() {
    if routineId == nil {
      let draft = GymPlanDraft(name: newName)
      model.plan = draft
      model.planStart = draft
      model.mode = .plan
      return
    }
    if case .open(let id) = request, let workout = appState.workouts.first(where: { $0.id == id }) { open(workout) }
  }
}

struct GymDetailTarget: Identifiable {
  var libraryId: String?
  let name: String
  var kg: Double?
  var id: String { "\(libraryId ?? "")\(name)" }

  init(libraryId: String?, name: String, kg: Double?) { (self.libraryId, self.name, self.kg) = (libraryId, name, kg) }
  init(key: WorkoutExerciseKey, name: String, kg: Double?) { self.init(libraryId: key.value.hasPrefix("lib:") ? String(key.value.dropFirst(4)) : nil, name: name, kg: kg) }
}

/// Words on the sky, dark or light as the sky asks.
private struct PhoneGymHero<Content: View>: View {
  @EnvironmentObject private var land: PhoneLand
  @ObservedObject var stage: LandscapeStage
  let places: GymPlaces
  @ViewBuilder let content: (Color) -> Content

  var body: some View {
    let ink = PhoneSky.ink(stage.takesDarkText)
    ZStack(alignment: .topLeading) { content(ink) }
      .foregroundStyle(ink)
      .animation(.easeInOut(duration: 0.5), value: stage.takesDarkText)
      .onChange(of: stage.takesDarkText, initial: true) { _, dark in PhoneStatusBar.set(dark ? .darkContent : .lightContent) }
      .onAppear { PhoneStatusBar.set(stage.takesDarkText ? .darkContent : .lightContent) }
      .onDisappear { land.followStatusBar() }
  }
}

/// Swiping in from the left edge goes back, also where a page draws its own bar.
private struct PhoneEdgeSwipe: UIViewControllerRepresentable {
  let isOn: Bool

  func makeUIViewController(context: Context) -> Finder { Finder() }
  func updateUIViewController(_ finder: Finder, context: Context) { finder.isOn = isOn }

  final class Finder: UIViewController, UIGestureRecognizerDelegate {
    var isOn = true
    private weak var swipe: UIGestureRecognizer?
    private weak var usual: UIGestureRecognizerDelegate?

    override func viewDidAppear(_ animated: Bool) {
      super.viewDidAppear(animated)
      guard let found = navigationController?.interactivePopGestureRecognizer, found.delegate !== self else { return }
      (swipe, usual) = (found, found.delegate)
      found.delegate = self
      found.isEnabled = true
    }

    override func viewWillDisappear(_ animated: Bool) {
      super.viewWillDisappear(animated)
      if swipe?.delegate === self { swipe?.delegate = usual }
    }

    func gestureRecognizerShouldBegin(_ gesture: UIGestureRecognizer) -> Bool { isOn && (navigationController?.viewControllers.count ?? 0) > 1 }
    func gestureRecognizer(_ gesture: UIGestureRecognizer, shouldBeRequiredToFailBy other: UIGestureRecognizer) -> Bool { true }
  }
}

extension View {
  /// For pushed pages that hide the system's bar; off while leaving would lose something.
  func phoneEdgeSwipe(_ isOn: Bool = true) -> some View { background(PhoneEdgeSwipe(isOn: isOn).frame(width: 0, height: 0).accessibilityHidden(true)) }

  /// Pushed pages keep clear of the floating tab bar.
  func phonePushedPage() -> some View {
    toolbar(.hidden, for: .tabBar)
      .safeAreaInset(edge: .bottom, spacing: 0) { Color.clear.frame(height: PhoneTabBarMetrics.reserved) }
  }
}
#endif
