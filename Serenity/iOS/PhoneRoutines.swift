#if os(iOS)
import SwiftUI

/// Four weeks of routines as a hill, then each one with its last seven days. Gym opens from here.
struct PhoneRoutinesView: View {
  @EnvironmentObject private var appState: AppState
  @EnvironmentObject private var sheets: PhoneSheets
  @EnvironmentObject private var land: PhoneLand
  @Environment(\.phoneTabIsShown) private var isShown
  @Environment(\.accessibilityReduceMotion) private var reduceMotion
  @StateObject private var list = PhoneListModel()
  @State private var touched: Int?
  @State private var gym: String?
  @State private var showsArchived = false

  var body: some View {
    NavigationStack {
      TimelineView(.everyMinute) { _ in page(Date()) }
        .toolbar(.hidden, for: .navigationBar)
        .navigationDestination(item: $gym) { id in
          PhoneGymView(routineId: id)
        }
        .fullScreenCover(item: $sheets.newWorkout) { new in
          PhoneGymView(routineId: nil, newName: new.name, close: { sheets.newWorkout = nil })
            .environment(\.serenityCompactLayout, true)
        }
        .onAppear { if isShown { land.followStatusBar() } }
    }
    .onChange(of: appState.focusedRoutineID, initial: true) { openFocused() }
    .onChange(of: isShown) { _, shown in
      if shown { openFocused() } else { touched = nil }
    }
    .onChange(of: appState.phoneTabAgain) { _, _ in if isShown { gym = nil } }
    .onChange(of: sheets.madeWorkout) { _, id in
      guard let id else { return }
      sheets.madeWorkout = nil
      gym = id
    }
  }

  /// Something else pointed here at one routine: a workout opens, any other is lit up for a moment.
  private func openFocused() {
    guard isShown, let id = appState.focusedRoutineID else { return }
    appState.focusedRoutineID = nil
    guard let routine = appState.routine(id: id) else { return }
    if routine.isWorkout { return gym = id }
    Task {
      try? await Task.sleep(for: .milliseconds(400))
      list.flash = id
      try? await Task.sleep(for: .milliseconds(200))
      list.flash = nil
    }
  }

  private func page(_ now: Date) -> some View {
    let all = appState.routineSummaries(now: now), today = all.filter(\.isScheduledToday), others = all.filter { !$0.isScheduledToday }
    let month = MonthShape.kept(routines: appState.routines, checks: appState.routineChecks, now: now)
    let done = today.filter { $0.today == .done }.count
    let day = touched.map { month.days[$0] }, last = MonthShape.u(day: MonthShape.count - 1), dot = touched.map(MonthShape.u(day:)) ?? last
    return PhoneLandPage(
      now: now,
      line: touched.map { $0 == MonthShape.count - 1 ? "Today, so far" : "kept on \(PhoneClock.day(month.days[$0].date, now: now))" } ?? line(today),
      labels: month.labels(now: now),
      pose: .place(dot, warm: MonthShape.u(day: 20)...1),
      hill: month.keptHill,
      hillKey: month.days.map { [$0.amount, $0.of] },
      list: list,
      touch: { place in touch(place.map(MonthShape.day(at:))) }
    ) {
      if let day {
        LandscapeFigure([.init(number: "\(day.amount)", unit: "of \(day.of)")])
      } else {
        PhoneCounted(value: Double(done)) { LandscapeFigure([.init(number: "\(Int($0.rounded()))", unit: today.isEmpty ? "today" : "of \(today.count)")]) }
      }
    } content: { _ in
      VStack(alignment: .leading, spacing: 0) {
        Button { sheets.open(.routine(RoutineDraft())) } label: {
          HStack(spacing: 10) {
            SerenityIconView(.plus, size: 20, line: 2.2).foregroundStyle(PhoneLook.sun)
            Text("Add a routine").look(PhoneText.row).foregroundStyle(PhoneLook.ink)
            Spacer(minLength: 0)
          }
          .padding(.horizontal, 18)
          .frame(minHeight: 56)
          .contentShape(Capsule())
          .background { PhonePillGround() }
        }
        .buttonStyle(.plain)
        .padding(EdgeInsets(top: 14, leading: 4, bottom: 10, trailing: 4))
        rows(today, now: now)
        if all.isEmpty { PhoneNothing("Small things you want to keep doing.\nA walk, a page, the gym.") }
        if !others.isEmpty {
          PhoneHeading("Not on today")
          rows(others, now: now)
        }
        archived
      }
    }
  }

  private func line(_ today: [RoutineSummary]) -> String {
    if today.isEmpty { return appState.routines.contains { !$0.archived } ? "Nothing is due today" : "Nothing to keep yet" }
    guard let next = today.first(where: { $0.today != .done && $0.today != .skipped }) else { return "All of them kept today" }
    let when = switch next.routine.timeOfDay {
    case .morning: " this morning"
    case .afternoon: " this afternoon"
    case .evening: " this evening"
    case .anytime: ""
    }
    return "done today. Next, \(next.routine.isWorkout ? next.routine.title : next.routine.title.prefix(1).lowercased() + next.routine.title.dropFirst())\(when)"
  }

  /// The numbers of a day under the finger.
  private func touch(_ day: Int?) {
    guard day != touched else { return }
    if day != nil { PhoneHaptics.selection() }
    touched = day
    land.stage.light(day.map { (MonthShape.u(day: $0) - 0.016)...(MonthShape.u(day: $0) + 0.016) })
  }

  private func rows(_ summaries: [RoutineSummary], now: Date) -> some View {
    ForEach(Array(summaries.enumerated()), id: \.element.id) { i, summary in
      let routine = summary.routine, isDone = summary.today == .done
      PhoneFaceRow(title: routine.title, note: note(summary, now: now), leads: routine.isWorkout, isLast: i == summaries.count - 1) {
        PhoneHaptics.selection()
        if routine.isWorkout { gym = routine.id } else { sheets.open(.routine(RoutineDraft(routine))) }
      } trailing: {
        Text(summary.countText).look(PhoneText.detail).foregroundStyle(PhoneLook.dim)
        if summary.isScheduledToday {
          Button(isDone ? "Done" : "Log") {
            PhoneHaptics.tick()
            Task { await appState.undoable(isDone ? "Taken back" : "Logged \(routine.title)", [.routine(routine.id)]) { await appState.toggleRoutineDone(id: routine.id) } }
          }
          .buttonStyle(PhoneGoStyle(quiet: isDone))
          .accessibilityLabel(isDone ? "\(routine.title) done today. Take it back" : "Log \(routine.title)")
        }
      } picture: {
        PhoneWeekBars(days: summary.bars)
      }
      .background { RoundedRectangle(cornerRadius: 18, style: .circular).fill(PhoneLook.sun.opacity(list.flash == routine.id ? 0.22 : 0)).animation(.easeOut(duration: list.flash == routine.id ? 0.1 : 1.6), value: list.flash) }
      .contextMenu {
        if summary.isScheduledToday, !isDone {
          let skipped = summary.today == .skipped
          Button(skipped ? "Back on today" : "Not today") { Task { await appState.undoable(skipped ? "\(routine.title) is on for today" : "\(routine.title), not today", [.routine(routine.id)]) { await appState.toggleRoutineSkip(id: routine.id) } } }
        }
        Button("Edit") { sheets.open(.routine(RoutineDraft(routine))) }
        Button("Archive") { Task { await appState.undoable("Archived \(routine.title)", [.routine(routine.id)]) { await appState.setRoutineArchived(id: routine.id, archived: true) } } }
      }
      .id("row-\(routine.id)")
    }
  }

  private func note(_ summary: RoutineSummary, now: Date) -> String {
    if summary.today == .skipped { return "Not today" }
    if summary.routine.isWorkout, let line = appState.workoutRowSummary(routineId: summary.id, now: now) { return line }
    return summary.routine.whenText
  }

  @ViewBuilder
  private var archived: some View {
    let old = appState.archivedRoutines
    if !old.isEmpty {
      PhoneFold(title: "Archived", count: old.count, isOpen: $showsArchived)
      if showsArchived {
        ForEach(old) { routine in
          HStack(spacing: 10) {
            Text(routine.title).look(PhoneText.body).foregroundStyle(PhoneLook.dim).frame(maxWidth: .infinity, alignment: .leading)
            Button("Bring back") { Task { await appState.undoable("\(routine.title) is back", [.routine(routine.id)]) { await appState.setRoutineArchived(id: routine.id, archived: false) } } }.buttonStyle(PhoneGoStyle(quiet: true))
          }
          .padding(.horizontal, 8)
          .frame(minHeight: 48)
        }
      }
    }
  }
}

/// The light raised pill of a page's one main button.
struct PhonePillGround: View {
  @Environment(\.colorScheme) private var scheme

  var body: some View {
    Capsule().fill(PhoneLook.card)
      .overlay(Capsule().stroke(Color.white.opacity(scheme == .dark ? 0.07 : 0), lineWidth: 1))
      .shadow(color: scheme == .dark ? .clear : Color(red: 0.11, green: 0.086, blue: 0.047).opacity(0.1), radius: 14, y: 10)
  }
}

/// A closed group at the end of a list.
struct PhoneFold: View {
  let title: String
  let count: Int
  @Binding var isOpen: Bool
  @Environment(\.accessibilityReduceMotion) private var reduceMotion

  var body: some View {
    Button { withAnimation(SerenityLook.Motion.calm(SerenityLook.Motion.row, reduceMotion)) { isOpen.toggle() } } label: {
      HStack(spacing: 4) {
        Text(title).look(PhoneText.note)
        Text("\(count)").look(PhoneText.note).opacity(0.7)
        Spacer(minLength: 0)
        SerenityIconView(.down, size: 18).rotationEffect(.degrees(isOpen ? 180 : 0))
      }
      .foregroundStyle(PhoneLook.dim)
      .padding(.horizontal, 8)
      .frame(minHeight: 48)
      .contentShape(Rectangle())
    }
    .buttonStyle(.plain)
    .accessibilityLabel("\(title), \(count)")
    .accessibilityHint(isOpen ? "Closes" : "Opens")
  }
}

extension MonthShape {
  /// "30 Nov", "7 Dec", "14", "21", "Today": the month is said when it changes.
  func labels(now: Date) -> [PhoneHillLabels.Label] {
    var month = 0
    return marks().map { i in
      guard i < days.count - 1 else { return .init(u: Self.u(day: i), text: "Today") }
      let parts = Calendar.current.dateComponents([.month, .day], from: days[i].date)
      defer { month = parts.month ?? 0 }
      return .init(u: Self.u(day: i), text: parts.month == month ? "\(parts.day ?? 0)" : "\(parts.day ?? 0) \(days[i].date.formatted(.dateTime.month(.abbreviated)))")
    }
  }
}

extension RoutineSummary {
  /// "2 of 3" for one counted per week, else its run: "21 days".
  var countText: String { weekProgress.map { "\($0.done) of \($0.target)" } ?? (streak > 0 ? streakLabel : "") }
}

extension RoutineEntity {
  /// "Every morning", "3 times a week, evening", "Mon, Wed".
  var whenText: String {
    let part: String? = switch timeOfDay {
    case .morning: "morning"
    case .afternoon: "afternoon"
    case .evening: "evening"
    case .anytime: nil
    }
    switch schedule {
    case .daily: return part.map { "Every \($0)" } ?? "Every day"
    case .timesPerWeek(let n): return (n == 1 ? "Once a week" : n == 2 ? "Twice a week" : "\(n) times a week") + (part.map { ", \($0)" } ?? "")
    case .weekdays: return schedule.title + (part.map { ", \($0)" } ?? "")
    }
  }
}

// MARK: - Add one, or change one

/// A routine while it is being added or changed.
struct RoutineDraft: Equatable {
  var id: String?
  var title = ""
  var kind = RoutineKind.standard
  var schedule = RoutineSchedule.daily
  var time = RoutineTimeOfDay.anytime
  var starter = WorkoutStarter.pushPullLegs

  init() {}

  init(_ routine: RoutineEntity) {
    id = routine.id
    title = routine.title
    kind = routine.kind
    schedule = routine.schedule
    time = routine.timeOfDay
  }
}

struct PhoneRoutineSheet: View {
  @EnvironmentObject private var appState: AppState
  @EnvironmentObject private var sheets: PhoneSheets
  @Environment(\.accessibilityReduceMotion) private var reduceMotion
  private let was: RoutineDraft
  @State private var draft: RoutineDraft
  @State private var misses: CGFloat = 0
  @State private var confirmsDelete = false
  @FocusState private var isNaming: Bool

  private enum Often: Hashable { case daily, weekdays, times(Int), days }

  init(draft: RoutineDraft) {
    was = draft
    _draft = State(initialValue: draft)
  }

  private var routine: RoutineEntity? { draft.id.flatMap { id in appState.routines.first { $0.id == id } } }

  var body: some View {
    PhoneSheetFrame {
      VStack(alignment: .leading, spacing: 0) {
        if draft.id == nil { Text("New routine").look(PhoneText.note).foregroundStyle(PhoneLook.dim).accessibilityAddTraits(.isHeader) }
        if draft.id == nil || was.kind == .standard {
          PhoneSegments(choices: [("Check-off", RoutineKind.standard), ("Workout", .workout)], selected: draft.kind) { kind in
            // A new workout is made on its own screen, with its exercises.
            if kind == .workout, draft.id == nil {
              sheets.close()
              sheets.newWorkout = PhoneSheets.NewWorkout(name: draft.title)
              return
            }
            withAnimation(SerenityLook.Motion.calm(SerenityLook.Motion.row, reduceMotion)) {
              draft.kind = kind
            }
          }
          .padding(.vertical, 12)
        }
        PhoneField(prompt: misses > 0 && isUnnamed ? "Give it a name first" : draft.kind == .workout ? "Name this workout" : "What do you want to keep doing?", text: $draft.title, style: PhoneText.sheetName)
          .focused($isNaming)
          .submitLabel(.done)
          .frame(minHeight: 52)
          .modifier(PhoneShake(times: misses))
        if draft.kind == .workout, routine?.plan == nil {
          PhoneFormTitle("Start from")
          PhoneChoices(choices: WorkoutStarter.allCases.map { ($0.rawValue, $0) }, selected: draft.starter) { draft.starter = $0 }
        }
        PhoneFormTitle("How often")
        PhoneChoices(choices: oftens, selected: often) { choose($0) }
        if case .weekdays(let days) = draft.schedule, often == .days { weekdays(days).padding(.top, 10).transition(.opacity) }
        PhoneFormTitle("When")
        PhoneChoices(choices: [("Morning", RoutineTimeOfDay.morning), ("Afternoon", .afternoon), ("Evening", .evening), ("Any time", .anytime)], selected: draft.time) { draft.time = $0 }
        if let routine { changes(routine) }
      }
    } foot: {
      Button("Cancel") { sheets.leave(appState) }.buttonStyle(PhoneGoStyle(quiet: true, wide: true))
      Button(draft.id == nil ? "Add" : "Save", action: save).buttonStyle(PhoneSaveStyle())
    }
    .onAppear {
      if draft.id == nil { isNaming = true }
      remember()
    }
    .onChange(of: draft) { remember() }
  }

  private var isUnnamed: Bool { draft.title.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty }

  private func remember() {
    let (was, draft) = (was, draft)
    sheets.unsaved = { draft == was || (was.id == nil && draft.title.isEmpty) ? nil : .routine(draft) }
  }

  // MARK: How often

  private var often: Often {
    switch draft.schedule {
    case .daily: .daily
    case .timesPerWeek(let n): .times(n)
    case .weekdays(let days): Set(days) == [2, 3, 4, 5, 6] ? .weekdays : .days
    }
  }

  private var oftens: [(title: String, value: Often)] {
    var all: [(title: String, value: Often)] = [("Every day", .daily), ("Weekdays", .weekdays), ("Chosen days", .days)]
    for n in 1...6 { all.append((n == 1 ? "Once a week" : n == 2 ? "Twice a week" : "\(n) times a week", .times(n))) }
    return all
  }

  private func choose(_ often: Often) {
    withAnimation(SerenityLook.Motion.calm(SerenityLook.Motion.row, reduceMotion)) {
      switch often {
      case .daily: draft.schedule = .daily
      case .weekdays: draft.schedule = .weekdays([2, 3, 4, 5, 6])
      case .times(let n): draft.schedule = .timesPerWeek(n)
      case .days: if self.often != .days { draft.schedule = .weekdays([Calendar.current.component(.weekday, from: Date())]) }
      }
    }
  }

  private func weekdays(_ days: [Int]) -> some View {
    HStack(spacing: 6) {
      ForEach(RoutineSchedule.orderedWeekdays(), id: \.self) { day in
        let isOn = days.contains(day)
        Button {
          PhoneHaptics.selection()
          let next = isOn ? days.filter { $0 != day } : (days + [day]).sorted()
          // At least one day, or it would never be due.
          if !next.isEmpty { draft.schedule = .weekdays(next) }
        } label: {
          Text(RoutineSchedule.shortWeekdaySymbol(day).prefix(2))
            .look(SerenityLook.TextStyle(size: 15, scalesWith: .subheadline, growth: 1.3))
            .foregroundStyle(isOn ? PhoneLook.background : PhoneLook.ink.opacity(0.76))
            .frame(maxWidth: .infinity, minHeight: 44)
            .background(isOn ? PhoneLook.ink : PhoneLook.ink.opacity(0.07), in: Capsule())
        }
        .buttonStyle(.plain)
        .accessibilityLabel(Calendar.current.standaloneWeekdaySymbols[day - 1])
        .accessibilityAddTraits(isOn ? .isSelected : [])
      }
    }
  }

  // MARK: What else can be done with it

  private func changes(_ routine: RoutineEntity) -> some View {
    let summary = appState.routineSummaries().first { $0.id == routine.id }, skipped = summary?.today == .skipped
    return VStack(alignment: .leading, spacing: 0) {
      if summary?.isScheduledToday == true, summary?.today != .done {
        link(skipped ? "Do it today after all" : "Not today", "It does not break your run") {
          act(skipped ? "\(routine.title) is on for today" : "\(routine.title), not today") { await appState.toggleRoutineSkip(id: routine.id) }
        }
      }
      link("Archive", "It keeps its history, and can come back") { act("Archived \(routine.title)") { await appState.setRoutineArchived(id: routine.id, archived: true) } }
      link("Delete", nil, isLate: true) { act("Deleted \(routine.title)") { await appState.deleteRoutine(id: routine.id) } }
    }
    .padding(.top, 18)
  }

  private func link(_ title: String, _ note: String?, isLate: Bool = false, _ run: @escaping () -> Void) -> some View {
    Button(action: run) {
      VStack(alignment: .leading, spacing: 0) {
        Text(title).look(PhoneText.body).foregroundStyle(isLate ? PhoneLook.late : PhoneLook.ink)
        if let note { Text(note).look(PhoneText.detail).foregroundStyle(PhoneLook.dim) }
      }
      .frame(maxWidth: .infinity, minHeight: 52, alignment: .leading)
      .contentShape(Rectangle())
    }
    .buttonStyle(.plain)
  }

  private func act(_ message: String, _ change: @escaping () async -> Void) {
    guard let id = draft.id else { return }
    sheets.close()
    PhoneHaptics.tick()
    Task { await appState.undoable(message, [.routine(id)], change: change) }
  }

  private func save() {
    guard !isUnnamed else {
      PhoneHaptics.warning()
      return withAnimation(.linear(duration: 0.4)) { misses += 1 }
    }
    let draft = draft, before = routine, name = draft.title.trimmingCharacters(in: .whitespacesAndNewlines)
    sheets.close()
    guard draft != was || before == nil else { return }
    PhoneHaptics.success()
    Task {
      var saved: String?
      let known = Set(appState.routines.map(\.id))
      if let before {
        await appState.undoable("\(name) changed", [.routine(before.id)]) {
          saved = await appState.saveRoutine(before, title: name, schedule: draft.schedule, timeOfDay: draft.time, kind: draft.kind, starter: draft.starter)
        }
      } else {
        saved = await appState.saveRoutine(nil, title: name, schedule: draft.schedule, timeOfDay: draft.time, kind: draft.kind, starter: draft.starter)
        if let saved, !known.contains(saved) { appState.offerUndo("Added \(name)") { [weak appState] in await appState?.deleteRoutine(id: saved) } }
      }
      // A new workout opens, so its sessions can be looked over.
      if draft.kind == .workout, before?.kind != .workout { sheets.madeWorkout = saved }
    }
  }
}

/// Two or three choices that exclude each other, in one strip.
struct PhoneSegments<Value: Hashable>: View {
  let choices: [(title: String, value: Value)]
  let selected: Value
  let choose: (Value) -> Void
  @Namespace private var marker
  @Environment(\.accessibilityReduceMotion) private var reduceMotion
  @Environment(\.colorScheme) private var scheme

  var body: some View {
    HStack(spacing: 0) {
      ForEach(choices, id: \.value) { choice in
        let isOn = choice.value == selected
        Button {
          PhoneHaptics.selection()
          choose(choice.value)
        } label: {
          Text(choice.title)
            .look(SerenityLook.TextStyle(size: 15, scalesWith: .subheadline, growth: 1.6))
            .lineLimit(1)
            .minimumScaleFactor(0.7)
            .foregroundStyle(isOn ? PhoneLook.ink : PhoneLook.dim)
            .frame(maxWidth: .infinity, minHeight: 38)
            .background {
              if isOn { Capsule().fill(scheme == .dark ? Color.white.opacity(0.14) : .white).shadow(color: .black.opacity(0.12), radius: 2, y: 1).matchedGeometryEffect(id: "on", in: marker) }
            }
            .contentShape(Capsule())
        }
        .buttonStyle(.plain)
        .accessibilityAddTraits(isOn ? .isSelected : [])
      }
    }
    .padding(3)
    .background(PhoneLook.ink.opacity(0.07), in: Capsule())
    .animation(SerenityLook.Motion.calm(SerenityLook.Motion.marker, reduceMotion), value: selected)
  }
}
#endif
