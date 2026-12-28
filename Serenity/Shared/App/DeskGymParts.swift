import SwiftUI

// MARK: - Numbers

/// A number that is typed in place, or moved by its step with the arrow keys.
struct DeskNumber: View {
  let value: Double
  let name: String
  var step = 1.0
  var width: CGFloat = 34
  var style = DeskText.style(14)
  var ink = DeskLook.ink
  var prompt = "–"
  let set: (Double) -> Void

  @State private var text = ""
  @FocusState private var types: Bool

  var body: some View {
    TextField("", text: Binding(get: { types ? text : shown }, set: { typed in
      guard types else { return }
      text = typed
      if let number = Double(typed.replacingOccurrences(of: ",", with: ".")) { set(number) } else if typed.isEmpty { set(0) }
    }))
    .textFieldStyle(.plain)
    .look(style)
    .monospacedDigit()
    .foregroundStyle(ink)
    .multilineTextAlignment(.trailing)
    .focused($types)
    .frame(width: width)
    .overlay(alignment: .trailing) { if shown.isEmpty, !types { Text(verbatim: prompt).look(style).foregroundStyle(DeskLook.dim).padding(.trailing, 3).allowsHitTesting(false) } }
    .onSubmit { types = false }
    .onKeyPress(.upArrow) { move(1) }
    .onKeyPress(.downArrow) { move(-1) }
#if os(iOS)
    .keyboardType(.decimalPad)
#endif
    .onChange(of: types) { _, typing in
      guard typing else { return }
      text = shown
#if os(macOS)
      // The click that began this sets the cursor when it ends; after it the whole number is chosen, to be typed over.
      Task {
        while NSEvent.pressedMouseButtons != 0 { try? await Task.sleep(for: .milliseconds(15)) }
        try? await Task.sleep(for: .milliseconds(30))
        if types { NSApp.windows.lazy.compactMap { $0.firstResponder as? NSTextView }.first { $0.string == text }?.selectAll(nil) }
      }
#endif
    }
    .accessibilityLabel(name)
  }

  private var shown: String { value > 0 ? WorkoutFormat.weight(value) : "" }

  private func move(_ way: Double) -> KeyPress.Result {
    let next = max(0, value + way * step)
    set(next)
    text = next > 0 ? WorkoutFormat.weight(next) : ""
    return .handled
  }
}

/// Less and more beside a number, there while the pointer is on its row.
struct DeskStep: View {
  let sign: String
  let name: String
  var width: CGFloat = 26
  let isShown: Bool
  let run: () -> Void
  @State private var isOver = false

  var body: some View {
    Button(action: run) {
      Text(verbatim: sign).look(DeskText.style(14)).foregroundStyle(isOver ? DeskLook.ink : DeskLook.mid)
        .frame(width: width, height: 28)
        .background(isOver ? DeskLook.selected : .clear, in: RoundedRectangle(cornerRadius: 7, style: .continuous))
        // Only the drawing hides, so that a click and VoiceOver always find it.
        .opacity(isShown ? (isOver ? 1 : 0.75) : DeskStep.rest)
        .contentShape(Rectangle())
    }
    .buttonStyle(.plain)
    .buttonRepeatBehavior(.enabled)
    .deskHover($isOver)
    .animation(.easeOut(duration: 0.12), value: isShown)
    .accessibilityLabel(name)
  }

#if os(macOS)
  static let rest = 0.0
#else
  static let rest = 0.75
#endif
}

/// A line of a menu that closes it.
struct DeskAct: View {
  let title: String
  var note = ""
  var isChosen = false
  @EnvironmentObject private var desk: DeskModel
  let run: () -> Void

  init(_ title: String, note: String = "", isChosen: Bool = false, run: @escaping () -> Void) { (self.title, self.note, self.isChosen, self.run) = (title, note, isChosen, run) }

  var body: some View { DeskMenuRow(title: title, note: note, isChosen: isChosen) { desk.menu = nil; run() } }
}

/// A name being typed where it stands.
struct DeskNaming: View {
  let was: String
  let prompt: String
  var style = DeskText.style(14)
  /// Without its own outline, where the place around it is one.
  var isBare = false
  var takesFocus = true
  var typed: ((String) -> Void)?
  let done: (String) -> Void
  let leave: () -> Void
  @State private var text = ""
  @FocusState private var types: Bool

  var body: some View {
    TextField("", text: $text, prompt: Text(prompt).foregroundStyle(DeskLook.dim))
      .textFieldStyle(.plain)
      .look(style)
      .foregroundStyle(DeskLook.ink)
      .focused($types)
      .padding(.horizontal, 9)
      .frame(height: 30)
      .overlay { if !isBare { RoundedRectangle(cornerRadius: 8, style: .continuous).strokeBorder(DeskLook.ink.opacity(0.4), lineWidth: 1).allowsHitTesting(false) } }
      .onSubmit { done(text); types = false }
      .onAppear { text = was; types = takesFocus }
      .onChange(of: text) { _, now in typed?(now) }
      .onChange(of: types) { old, now in if old, !now { text == was ? leave() : typed == nil ? done(text) : () } }
      .accessibilityLabel(prompt)
  }
}

// MARK: - The moving body

/// The exercise on show, moving, with what matters about it.
struct DeskStage: View {
  enum Size { case side, small, large }
  let picked: PickedExercise
  let kg: Double?
  var size = Size.side
  /// Nil where there is no room for more over it.
  var howTo: (() -> Void)?

  var body: some View {
    let movement = MovementLibrary.shared.entry(libraryId: picked.libraryId), exercise = ExerciseLibrary.shared.exercise(id: picked.libraryId)
    let layout = size == .small ? AnyLayout(HStackLayout(spacing: 0)) : AnyLayout(VStackLayout(alignment: .leading, spacing: 0))
    layout {
      Group {
        if let movement {
          MovementStand(clip: movement.id, kg: kg, foot: 8, head: 8, turns: true)
        } else if exercise != nil {
          ExerciseDrawingView(libraryId: picked.libraryId, size: 118, animated: true, cornerRadius: 10)
        } else {
          Text("Yours, so there is no picture").look(DeskText.detail).foregroundStyle(DeskLook.dim)
        }
      }
      .frame(maxWidth: size == .small ? 176 : .infinity)
      .frame(width: size == .small ? 176 : nil)
      .frame(minHeight: size == .large ? 170 : size == .small ? 178 : 270, maxHeight: size == .large ? 352 : size == .small ? 178 : 270)
      .accessibilityElement()
      .accessibilityLabel("\(picked.name), moving")
      VStack(alignment: .leading, spacing: 0) {
        Text(verbatim: picked.name).look(DeskText.style(size == .large ? 17 : 15, .medium)).foregroundStyle(DeskLook.ink).lineLimit(2)
        Text(verbatim: facts(exercise)).look(DeskText.detail).foregroundStyle(DeskLook.dim).padding(.top, 1)
        if let tip = GymPlan.tip(picked.libraryId) { Text(verbatim: tip).look(DeskText.nav).foregroundStyle(DeskLook.mid).padding(.top, 6) }
        if let plates = GymPlan.plates(picked.libraryId, kg: kg) { Text(verbatim: plates).look(DeskText.detail).foregroundStyle(DeskLook.dim).padding(.top, 4) }
        if exercise != nil, let howTo { Button("How to", action: howTo).buttonStyle(DeskQuietStyle(look: .faint, height: 26, padding: 0, text: DeskText.detail)).padding(.top, 3) }
      }
      .fixedSize(horizontal: false, vertical: true)
      .frame(maxWidth: .infinity, alignment: .leading)
      .padding(size == .small ? EdgeInsets(top: 6, leading: 4, bottom: 6, trailing: 16) : EdgeInsets(top: 0, leading: 18, bottom: 11, trailing: 18))
    }
    .background(DeskLook.raised, in: RoundedRectangle(cornerRadius: 12, style: .continuous))
    .clipShape(RoundedRectangle(cornerRadius: 12, style: .continuous))
  }

  private func facts(_ exercise: LibraryExercise?) -> String {
    [GymPlan.group(picked.libraryId)?.rawValue ?? "Yours", exercise.map { $0.equipment.first?.lowercased() ?? "no equipment" }].compactMap { $0 }.joined(separator: ", ")
  }
}

// MARK: - Finding an exercise

/// What narrows the list of exercises, over it.
struct DeskExerciseFilter: View {
  @Binding var query: String
  @Binding var scope: ExerciseCatalogue.Scope
  @Binding var gear: ExerciseGear?
  var prompt = "Find an exercise"
  var startsTyping = false
  /// Closes the list this stands over; nil where it always shows.
  var done: (() -> Void)?
  @EnvironmentObject private var desk: DeskModel
  @FocusState private var types: Bool

  var body: some View {
    VStack(alignment: .leading, spacing: 6) {
      HStack(spacing: 4) {
        HStack(spacing: 9) {
          SerenityIconView(.find, size: 16).foregroundStyle(DeskLook.dim)
          TextField("", text: $query, prompt: Text(prompt).foregroundStyle(DeskLook.dim)).textFieldStyle(.plain).look(DeskText.body).foregroundStyle(DeskLook.ink).focused($types).accessibilityLabel(prompt)
          if !query.isEmpty { DeskIconButton(icon: .close, label: "Clear", size: 22, iconSize: 13) { query = "" } }
        }
        .modifier(DeskFindBox(isOn: types))
        .onTapGesture { types = true }
        if let done { Button("Done", action: done).buttonStyle(DeskQuietStyle(height: 36, padding: 10)).help("Close the list (esc)") }
      }
      SerenityFlowLayout(spacing: 2) {
        ForEach(scopes, id: \.name) { item in
          Button(item.name) { scope = item.scope }.buttonStyle(DeskScopeStyle(isOn: scope == item.scope)).accessibilityAddTraits(scope == item.scope ? .isSelected : [])
        }
        DeskScopeMenu(id: "gear", text: gear?.rawValue ?? "Gear", isOn: gear != nil) {
          VStack(spacing: 0) {
            DeskAct("Any gear", isChosen: gear == nil) { gear = nil }
            ForEach(ExerciseGear.allCases) { one in DeskAct(one.rawValue, isChosen: gear == one) { gear = one } }
          }
        }
      }
      .padding(.leading, -2)
    }
    .onAppear { if startsTyping { types = true } }
  }

  private var scopes: [(name: String, scope: ExerciseCatalogue.Scope)] { [("All", .all), ("Yours", .yours)] + MuscleGroup.allCases.map { ($0.rawValue, .group($0)) } }
}

/// The outline of the box for finding an exercise.
struct DeskFindBox: ViewModifier {
  var isOn = false

  func body(content: Content) -> some View {
    content
      .padding(.horizontal, 12)
      .frame(maxWidth: .infinity, alignment: .leading)
      .frame(height: 36)
      .overlay(RoundedRectangle(cornerRadius: 9, style: .continuous).strokeBorder(isOn ? DeskLook.ink.opacity(0.3) : DeskLook.hairline, lineWidth: 1).allowsHitTesting(false))
      .contentShape(Rectangle())
  }
}

private struct DeskScopeStyle: ButtonStyle {
  let isOn: Bool
  func makeBody(configuration: Configuration) -> some View { Shape(isOn: isOn, label: configuration.label) }

  private struct Shape: View {
    let isOn: Bool
    let label: ButtonStyleConfiguration.Label
    @State private var isOver = false
    var body: some View {
      label.look(DeskText.detail).lineLimit(1).foregroundStyle(isOn || isOver ? DeskLook.ink : DeskLook.dim).padding(.horizontal, 8).frame(height: 26)
        .background(isOn ? DeskLook.pressed : .clear, in: RoundedRectangle(cornerRadius: 7, style: .continuous)).contentShape(Rectangle()).deskHover($isOver)
    }
  }
}

private struct DeskScopeMenu<Menu: View>: View {
  let id: String
  let text: String
  let isOn: Bool
  @ViewBuilder let menu: () -> Menu
  @EnvironmentObject private var desk: DeskModel

  var body: some View {
    let isOpen = desk.menu?.id == id
    Button { desk.menu = isOpen ? nil : DeskMenu(id: id, width: 176, content: AnyView(menu())) } label: {
      HStack(spacing: 3) { Text(verbatim: text); SerenityIconView(.down, size: 13) }
    }
    .buttonStyle(DeskScopeStyle(isOn: isOn || isOpen))
    .anchorPreference(key: DeskMenuKey.self, value: .bounds) { isOpen ? $0 : nil }
  }
}

/// One line of the list of exercises.
struct DeskExerciseRow: View {
  let entry: ExerciseCatalogue.Entry
  let isThere: Bool
  let isShown: Bool
  var verb = "Add"
  let show: () -> Void
  let add: () -> Void
  @State private var isOver = false

  var body: some View {
    HStack(spacing: 10) {
      Text(verbatim: entry.name).look(DeskText.body).foregroundStyle(isThere ? DeskLook.dim : DeskLook.ink).fixedSize(horizontal: false, vertical: true).padding(.vertical, 5).frame(maxWidth: .infinity, alignment: .leading)
      Text(verbatim: entry.lastWeight.flatMap { $0 > 0 ? "\(WorkoutFormat.weight($0)) kg" : nil } ?? GymPlan.group(entry.libraryId)?.rawValue ?? "Yours").look(DeskText.detail).monospacedDigit().foregroundStyle(DeskLook.dim).lineLimit(1).fixedSize()
      Button(action: add) { SerenityIconView(isThere ? .tick : .plus, size: 16).foregroundStyle(isThere ? DeskLook.dim : isOver ? DeskLook.ink : DeskLook.mid).frame(width: 28, height: 28).contentShape(Rectangle()) }
        .buttonStyle(.plain).disabled(isThere).accessibilityLabel("\(isThere ? "Already in:" : verb) \(entry.name)")
    }
    .padding(EdgeInsets(top: 0, leading: 10, bottom: 0, trailing: 6))
    .frame(minHeight: 38)
    .background(isShown ? DeskLook.selected : isOver ? DeskLook.hover : .clear, in: RoundedRectangle(cornerRadius: 8, style: .continuous))
    .contentShape(Rectangle())
    .deskHover($isOver)
    .onTapGesture(perform: show)
    .accessibilityElement(children: .contain)
    .accessibilityAction(named: "Show it", show)
  }
}

/// The last line of a search: what was typed, as an exercise of his own.
struct DeskOwnExercise: View {
  let name: String
  let add: () -> Void
  var body: some View {
    Button(action: add) {
      HStack(spacing: 8) { SerenityIconView(.plus, size: 16).foregroundStyle(DeskLook.accent); Text("Add “\(name)” as your own"); Spacer(minLength: 0) }.look(DeskText.body).lineLimit(1)
    }
    .buttonStyle(DeskQuietStyle(height: 38, padding: 10, text: DeskText.body))
  }
}

// MARK: - Over the page

/// A large card over the window, dimmed and placed as `DeskSheetView` is.
struct DeskOver<Content: View>: View {
  let width: CGFloat
  let height: CGFloat
  let close: () -> Void
  @ViewBuilder let content: Content
  @Environment(\.colorScheme) private var scheme

  var body: some View {
    ZStack(alignment: .top) {
      Color.black.opacity(scheme == .dark ? 0.6 : 0.2).ignoresSafeArea().contentShape(Rectangle()).onTapGesture(perform: close).accessibilityHidden(true).transition(.opacity)
      content.frame(maxWidth: width, maxHeight: height).modifier(DeskFloat(radius: 14)).padding(EdgeInsets(top: 58, leading: 24, bottom: 24, trailing: 24)).accessibilityAddTraits(.isModal).accessibilityAction(.escape, close)
        .transition(.opacity.combined(with: .offset(y: -8)).combined(with: .scale(scale: 0.985)))
    }
    .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
  }
}

/// Choosing an exercise: in another's place, or for a past workout.
struct GymPick: View {
  @EnvironmentObject private var appState: AppState
  let title: String
  let note: String
  var instead: PickedExercise?
  var there: Set<WorkoutExerciseKey> = []
  let close: () -> Void
  let pick: (PickedExercise) -> Void

  @State private var query = ""
  @State private var scope = ExerciseCatalogue.Scope.all
  @State private var gear: ExerciseGear?
  @State private var shown: PickedExercise?
  @State private var catalogue: ExerciseCatalogue?

  var body: some View {
    let results = (catalogue?.results(query, scope: scope, gear: gear) ?? []).filter { $0.picked != instead }, look = shown ?? instead ?? results.first?.picked
    DeskOver(width: 720, height: 560, close: close) {
      HStack(alignment: .top, spacing: 22) {
        VStack(alignment: .leading, spacing: 0) {
          Text(verbatim: title).look(DeskText.style(18, .semibold, tracking: -0.014)).foregroundStyle(DeskLook.ink).lineLimit(2)
          Text(verbatim: note).look(DeskText.body).foregroundStyle(DeskLook.mid).padding(.top, 2).padding(.bottom, 14)
          DeskExerciseFilter(query: $query, scope: $scope, gear: $gear, startsTyping: true)
          ScrollView {
            LazyVStack(spacing: 0) {
              ForEach(results) { entry in
                DeskExerciseRow(entry: entry, isThere: there.contains(entry.key), isShown: look == entry.picked, verb: instead == nil ? "Add" : "Use", show: { shown = entry.picked }) { pick(entry.picked) }
                  .onHover { if $0 { shown = entry.picked } }
              }
              if let own = catalogue?.ownName(query) { DeskOwnExercise(name: own) { pick(PickedExercise(libraryId: nil, name: own)) } }
            }
          }
          .scrollIndicators(.never)
          .padding(.horizontal, -8)
          .padding(.top, 6)
        }
        .frame(maxWidth: .infinity)
        VStack(alignment: .trailing, spacing: 12) {
          DeskIconButton(icon: .close, label: "Close", size: 28, iconSize: 14, hint: "Close (esc)", action: close)
          if let look { DeskStage(picked: look, kg: GymPlan.lastWeight(WorkoutExerciseKey(libraryId: look.libraryId, name: look.name), before: "9999", in: appState.workouts)) }
        }
        .frame(width: 290)
      }
      .padding(EdgeInsets(top: 20, leading: 22, bottom: 0, trailing: 22))
    }
    .onAppear {
      if catalogue == nil { catalogue = ExerciseCatalogue(workouts: appState.workouts, plans: appState.routines.compactMap(\.plan)) }
      if let group = GymPlan.group(instead?.libraryId) { scope = .group(group) }
    }
  }
}

/// One exercise, large: steps, mistakes and how it went lately.
struct DeskHowTo: View {
  @EnvironmentObject private var appState: AppState
  let target: GymDetailTarget
  let close: () -> Void
  @State private var mistake: MovementMistake?

  var body: some View {
    let exercise = ExerciseLibrary.shared.exercise(id: target.libraryId), movement = MovementLibrary.shared.entry(libraryId: target.libraryId), today = appState.workoutDayKey()
    let history = WorkoutLogic.history(of: WorkoutExerciseKey(libraryId: target.libraryId, name: target.name), before: "9999", in: appState.workouts), kg = target.kg ?? history.first?.sets.map(\.weight).max()
    let ghosts = movement?.mistakes.filter(\.hasGhost) ?? [], spoken = movement?.mistakes.filter { !$0.hasGhost } ?? []
    DeskOver(width: 780, height: 560, close: close) {
      HStack(alignment: .top, spacing: 0) {
        if let movement {
          VStack(alignment: .leading, spacing: 0) {
            MovementStand(clip: movement.id, kg: kg, mistake: mistake, foot: 20, head: 20, turns: true).frame(maxHeight: 420).frame(maxHeight: .infinity).accessibilityHidden(true)
            Text(verbatim: mistake.map { "The faint one: \($0.label.prefix(1).lowercased() + $0.label.dropFirst())" } ?? GymPlan.plates(target.libraryId, kg: kg) ?? "Drag to turn it").look(DeskText.detail).foregroundStyle(DeskLook.dim).padding(EdgeInsets(top: 0, leading: 22, bottom: 18, trailing: 22))
          }
          .frame(width: 372)
          .background(DeskLook.raised)
        }
        VStack(alignment: .leading, spacing: 0) {
          HStack(alignment: .top) {
            VStack(alignment: .leading, spacing: 1) {
              Text(verbatim: target.name).look(DeskText.style(18, .semibold, tracking: -0.014)).foregroundStyle(DeskLook.ink).fixedSize(horizontal: false, vertical: true)
              Text(verbatim: exercise.map { ([$0.muscles.joined(separator: " and ")] + ($0.secondary.isEmpty ? [] : ["with \($0.secondary.joined(separator: ", ").lowercased())"])).joined(separator: ", ") } ?? "Your own exercise").look(DeskText.detail).foregroundStyle(DeskLook.dim)
            }
            Spacer(minLength: 8)
            DeskIconButton(icon: .close, label: "Close", size: 28, iconSize: 14, hint: "Close (esc)", action: close)
          }
          .padding(EdgeInsets(top: 20, leading: 24, bottom: 12, trailing: 16))
          ScrollView {
            VStack(alignment: .leading, spacing: 0) {
              ForEach(Array((exercise?.steps ?? []).enumerated()), id: \.offset) { i, step in
                HStack(alignment: .firstTextBaseline, spacing: 10) {
                  Text(verbatim: "\(i + 1)").look(DeskText.detail).monospacedDigit().foregroundStyle(DeskLook.dim).frame(width: 12, alignment: .trailing)
                  Text(verbatim: step).look(DeskText.body).lineSpacing(3).foregroundStyle(DeskLook.ink).fixedSize(horizontal: false, vertical: true)
                }
                .padding(.vertical, 4)
              }
              if !ghosts.isEmpty || !spoken.isEmpty {
                heading("Mistakes to avoid")
                if !ghosts.isEmpty {
                  SerenityFlowLayout(spacing: 4) {
                    choice("Right form", nil)
                    ForEach(ghosts) { choice($0.label, $0) }
                  }
                }
                if !spoken.isEmpty { Text(verbatim: (ghosts.isEmpty ? "" : "Also: ") + spoken.map { $0.label.prefix(1).lowercased() + $0.label.dropFirst() }.joined(separator: ", ")).look(DeskText.detail).foregroundStyle(DeskLook.dim).padding(.top, 6) }
              }
              if !history.isEmpty {
                heading("Lately")
                ForEach(Array(history.prefix(4).enumerated()), id: \.offset) { _, last in
                  HStack {
                    Text(verbatim: WorkoutFormat.day(last.day, today: today).capitalizedFirst).foregroundStyle(DeskLook.dim)
                    Spacer(minLength: 16)
                    Text(verbatim: WorkoutFormat.sets(last.sets)).monospacedDigit().foregroundStyle(DeskLook.ink)
                  }
                  .look(DeskText.nav).frame(minHeight: 30)
                }
              }
              ForEach(exercise?.credits ?? [], id: \.self) { Text(verbatim: $0).look(DeskText.style(11.5)).foregroundStyle(DeskLook.dim).padding(.top, 10) }
            }
            .padding(EdgeInsets(top: 0, leading: 24, bottom: 22, trailing: 24))
          }
          .scrollIndicators(.never)
        }
      }
    }
  }

  private func heading(_ text: String) -> some View { Text(verbatim: text).look(DeskText.nav).foregroundStyle(DeskLook.mid).padding(.top, 20).padding(.bottom, 7).accessibilityAddTraits(.isHeader) }

  private func choice(_ name: String, _ one: MovementMistake?) -> some View {
    Button(name) { mistake = one }.buttonStyle(DeskScopeStyle(isOn: mistake == one)).accessibilityAddTraits(mistake == one ? .isSelected : [])
  }
}
