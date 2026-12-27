import SwiftUI

/// Four weeks of one routine, a square for each day, today last.
struct RoutineMonth: Equatable {
  /// Oldest first. The last seven are the days the other screens show as bars.
  let days: [RoutineSummary.Bar]

  static func of(_ summary: RoutineSummary, checks: [String: RoutineCheckStatus], now: Date = Date(), calendar: Calendar = .current) -> RoutineMonth {
    let today = RoutineDay.current(now: now, calendar: calendar)
    let older = (7..<28).reversed().map { back -> RoutineSummary.Bar in
      let day = calendar.date(byAdding: .day, value: -back, to: today) ?? today
      let mark: RoutineDayMark = switch checks[RoutineDay.key(for: day, calendar: calendar)] { case .done: .done; case .skipped: .skipped; case nil: .open }
      return RoutineSummary.Bar(mark: mark, isToday: false, isBeforeThisWeek: true)
    }
    return RoutineMonth(days: older + summary.bars)
  }

  /// "30 Nov" over the first day of each group of seven, but the last.
  static func labels(now: Date = Date(), calendar: Calendar = .current) -> [String] {
    let today = RoutineDay.current(now: now, calendar: calendar)
    return [27, 20, 13].map { (calendar.date(byAdding: .day, value: -$0, to: today) ?? today).formatted(.dateTime.day().month(.abbreviated)) } + ["Last 7 days"]
  }

  /// Kept out of what was due in four weeks, never over 100.
  static func kept(_ routines: [RoutineEntity], checks: [RoutineCheckEntity], now: Date = Date(), calendar: Calendar = .current) -> Int? {
    let today = RoutineDay.current(now: now, calendar: calendar), days = (0..<28).compactMap { calendar.date(byAdding: .day, value: -$0, to: today) }
    var kept = 0.0, due = 0.0
    for routine in routines where !routine.archived {
      let mine = Dictionary(checks.filter { $0.routineId == routine.id }.map { ($0.day, $0.status) }, uniquingKeysWith: { $1 })
      let born = RoutineStreaks.firstDay(of: routine, days: mine.keys, calendar: calendar)
      func status(_ day: Date) -> RoutineCheckStatus? { mine[RoutineDay.key(for: day, calendar: calendar)] }
      // Skipping does not break the run, and today still has time.
      let counted = days.filter { $0 >= born && status($0) != .skipped && ($0 != today || status($0) == .done) }
      let done = Double(counted.count { status($0) == .done })
      let wanted: Double = if case .timesPerWeek(let n) = routine.schedule { (Double(counted.count) / 7 * Double(n)).rounded(.down) } else { Double(counted.count { RoutineStreaks.isScheduled(routine.schedule, on: $0, calendar: calendar) }) }
      kept += min(done, max(wanted, done > 0 ? 1 : 0))
      due += max(wanted, done > 0 ? 1 : 0)
    }
    return due > 0 ? Int((kept / due * 100).rounded()) : nil
  }
}

/// Routines with four weeks of squares, and Gym and a new workout inside it.
struct DeskRoutinesPage: View {
  @EnvironmentObject private var appState: AppState
  @EnvironmentObject private var desk: DeskModel
  @ObservedObject var gym: DeskGymModel
  @Environment(\.accessibilityReduceMotion) private var reduceMotion

  private var routine: RoutineEntity? { gym.routineId.flatMap(appState.routine(id:)).flatMap { $0.isWorkout ? $0 : nil } }

  var body: some View {
    ZStack {
      if gym.isMaking, let draft = gym.draft {
        DeskNewWorkout(gym: gym, draft: draft).transition(.opacity.combined(with: .offset(x: 22)))
      } else if let routine {
        DeskGymPage(gym: gym, routine: routine).id(routine.id).transition(.opacity.combined(with: .offset(x: 22)))
      } else {
        TimelineView(.everyMinute) { context in DeskRoutineList(gym: gym, now: DeskNow.date(context.date)) }.transition(.opacity)
      }
    }
    .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
    .onChange(of: appState.focusedRoutineID, initial: true) { _, id in
      guard let id else { return }
      appState.focusedRoutineID = nil
      guard let routine = appState.routine(id: id) else { return }
      if routine.isWorkout { gym.enter(id) } else { gym.leave(); gym.row = id }
    }
    // Deleted here or on another device: its page goes.
    .onChange(of: routine == nil) { _, isGone in if isGone, gym.routineId != nil { gym.leave() } }
  }
}

/// The exercises to choose from and one exercise explained: over the window, as every sheet is.
struct DeskGymOver: View {
  @EnvironmentObject private var appState: AppState
  @ObservedObject var gym: DeskGymModel
  @Environment(\.accessibilityReduceMotion) private var reduceMotion

  var body: some View {
    over
      .animation(SerenityLook.Motion.calm(SerenityLook.Motion.ease(0.26), reduceMotion), value: gym.picking)
      .animation(SerenityLook.Motion.calm(SerenityLook.Motion.ease(0.26), reduceMotion), value: gym.target)
  }

  @ViewBuilder
  private var over: some View {
    if let target = gym.target {
      DeskHowTo(target: target) { gym.target = nil }
    } else if let picking = gym.picking {
      switch picking {
      case .tonight(let exercise):
        GymPick(title: "Instead of \(exercise.name)", note: "Just for tonight. The plan stays.", instead: PickedExercise(libraryId: exercise.libraryId, name: exercise.name), close: { gym.picking = nil }) { picked in
          let session = gym.session(appState)
          gym.picking = nil
          guard let id = gym.routineId, let session else { return }
          gym.changed[exercise.id] = nil
          Task { await appState.undoable("\(picked.name), just for tonight", [.routine(id)]) { await appState.swapToday(exercise.id, for: picked, routineId: id, sessionId: session.id) } }
        }
      case .plan(let exercise):
        GymPick(title: "Instead of \(exercise.name)", note: "In the plan, with the same sets", instead: PickedExercise(libraryId: exercise.libraryId, name: exercise.name), there: Set(gym.draft?.session.exercises.map(\.key) ?? []), close: { gym.picking = nil }) { picked in
          gym.picking = nil
          gym.look = nil
          let kg = GymPlan.lastWeight(WorkoutExerciseKey(libraryId: picked.libraryId, name: picked.name), before: "9999", in: appState.workouts)
          gym.edit(appState, "\(picked.name) in place of \(exercise.name)") { $0.swap(exercise.id, for: picked, weight: kg) }
        }
      case .past:
        GymPick(title: "Add an exercise", note: "To this workout", there: Set(gym.correction?.workout.log.exercises.map(\.key) ?? []), close: { gym.picking = nil }) { picked in
          gym.picking = nil
          gym.correction?.add([picked], history: appState.workouts)
        }
      }
    }
  }
}

private struct DeskRoutineList: View {
  @EnvironmentObject private var appState: AppState
  @EnvironmentObject private var desk: DeskModel
  @ObservedObject var gym: DeskGymModel
  let now: Date

  var body: some View {
    let all = appState.routineSummaries(now: now), due = all.filter { $0.isScheduledToday || $0.today == .done }, done = due.filter { $0.today == .done }.count, archived = appState.routines.filter(\.archived)
    let checks = Dictionary(grouping: appState.routineChecks, by: \.routineId).mapValues { Dictionary($0.map { ($0.day, $0.status) }, uniquingKeysWith: { $1 }) }
    ScrollView {
      VStack(alignment: .leading, spacing: 0) {
        HStack(alignment: .bottom, spacing: 20) {
          VStack(alignment: .leading, spacing: 2) {
            Text("Routines").look(DeskText.title).foregroundStyle(DeskLook.ink).frame(height: 32).accessibilityAddTraits(.isHeader)
            Text(verbatim: all.isEmpty ? "Nothing yet" : due.isEmpty ? "Nothing asks for today" : "\(done) of \(due.count) done today").look(DeskText.body).foregroundStyle(DeskLook.mid).frame(height: 20)
          }
          .frame(maxWidth: .infinity, alignment: .leading)
          if let kept = RoutineMonth.kept(appState.routines, checks: appState.routineChecks, now: now) { DeskFigure(line: "Kept in four weeks", number: "\(kept)", unit: "%") }
        }
        .frame(height: 64, alignment: .bottom)
        VStack(spacing: 0) {
          if !all.isEmpty { labels }
          ForEach(all) { summary in DeskMonthRow(gym: gym, summary: summary, month: .of(summary, checks: checks[summary.id] ?? [:], now: now), now: now) }
        }
        .padding(.horizontal, -12)
        .padding(.top, 26)
        Text("Add a routine").look(DeskText.nav).foregroundStyle(DeskLook.mid).padding(.top, 26).padding(.bottom, 10).accessibilityAddTraits(.isHeader)
        adding
        if !archived.isEmpty { archive(archived).padding(.top, 26) }
      }
      .padding(EdgeInsets(top: 30, leading: DeskPage.edge, bottom: 60, trailing: DeskPage.edge))
      .deskColumn()
    }
    .scrollIndicators(.never)
  }

  private var labels: some View {
    HStack(spacing: 11) {
      Spacer(minLength: 0)
      ForEach(Array(RoutineMonth.labels(now: now).enumerated()), id: \.offset) { _, text in Text(verbatim: text).look(DeskText.style(12)).foregroundStyle(DeskLook.dim).frame(width: 88) }
    }
    .padding(.trailing, 14 + 16 + 15 + 58 + 15)
    .frame(height: 0)
    .offset(y: 2)
    .accessibilityHidden(true)
  }

  @ViewBuilder
  private var adding: some View {
    if gym.newName != nil {
      HStack(spacing: 6) {
        DeskNaming(was: "", prompt: "What do you want to keep doing?", style: DeskText.field, isBare: true, typed: { gym.newName = $0 }, done: add, leave: {})
        Button("Add") { add(gym.newName ?? "") }.buttonStyle(DeskQuietStyle(look: .strong)).disabled((gym.newName ?? "").trimmingCharacters(in: .whitespaces).isEmpty)
        Button("Cancel") { gym.newName = nil }.buttonStyle(DeskQuietStyle(look: .faint, padding: 10))
      }
      .padding(EdgeInsets(top: 8, leading: 5, bottom: 8, trailing: 8))
      .background(DeskLook.raised, in: RoundedRectangle(cornerRadius: 11, style: .continuous))
      .overlay(RoundedRectangle(cornerRadius: 11, style: .continuous).strokeBorder(DeskLook.ink.opacity(0.16), lineWidth: 1).allowsHitTesting(false))
      .frame(maxWidth: 536)
    } else {
      HStack(spacing: 8) {
        DeskKind(name: "Check-off", note: "One tap a day marks it done") { gym.row = nil; gym.newName = "" }
        DeskKind(name: "Workout", note: "Sessions, sets and the moving body") { withAnimation(SerenityLook.Motion.ease(0.36)) { gym.make() } }
      }
    }
  }

  private func add(_ name: String) {
    let name = name.trimmingCharacters(in: .whitespacesAndNewlines)
    guard !name.isEmpty else { return appState.showToast("Give it a name first") }
    gym.newName = nil
    Task {
      guard let id = await appState.saveRoutine(nil, title: name, schedule: .daily, timeOfDay: .anytime, kind: .standard) else { return }
      // How often and when are asked in its open row.
      gym.row = id
      appState.offerUndo("Added \(name)") { [weak appState] in await appState?.deleteRoutine(id: id) }
    }
  }

  private func archive(_ list: [RoutineEntity]) -> some View {
    VStack(alignment: .leading, spacing: 0) {
      Button { withAnimation(SerenityLook.Motion.ease(0.3)) { gym.showsArchived.toggle() } } label: {
        HStack(spacing: 6) { Text(verbatim: "Archived, \(list.count)"); SerenityIconView(.down, size: 14).rotationEffect(.degrees(gym.showsArchived ? 180 : 0)) }
      }
      .buttonStyle(DeskQuietStyle(padding: 0))
      if gym.showsArchived {
        ForEach(list) { routine in
          HStack(spacing: 4) {
            Text(verbatim: routine.title).look(DeskText.row).foregroundStyle(DeskLook.mid).lineLimit(1).frame(maxWidth: .infinity, alignment: .leading)
            Button("Bring back") { Task { await appState.undoable("\(routine.title) is back", [.routine(routine.id)]) { await appState.setRoutineArchived(id: routine.id, archived: false) } } }.buttonStyle(DeskQuietStyle())
            DeskIconButton(icon: .bin, label: "Delete \(routine.title)", size: 30) { Task { await appState.undoable("Deleted \(routine.title)", [.routine(routine.id)]) { await appState.deleteRoutine(id: routine.id) } } }
          }
          .frame(height: 44)
        }
      }
    }
  }
}

private struct DeskKind: View {
  let name: String
  let note: String
  let open: () -> Void
  @State private var isOver = false

  var body: some View {
    Button(action: open) {
      VStack(alignment: .leading, spacing: 1) {
        Text(verbatim: name).look(DeskText.row).foregroundStyle(DeskLook.ink)
        Text(verbatim: note).look(DeskText.detail).foregroundStyle(DeskLook.dim)
      }
      .lineLimit(1)
      .padding(EdgeInsets(top: 13, leading: 15, bottom: 13, trailing: 15))
      .frame(maxWidth: 264, alignment: .leading)
      .background(isOver ? DeskLook.pressed : DeskLook.raised, in: RoundedRectangle(cornerRadius: 10, style: .continuous))
      .contentShape(Rectangle())
    }
    .buttonStyle(.plain)
    .deskHover($isOver)
  }
}

/// A routine with its four weeks. A workout opens its page, any other opens in place.
private struct DeskMonthRow: View {
  @EnvironmentObject private var appState: AppState
  @EnvironmentObject private var desk: DeskModel
  @ObservedObject var gym: DeskGymModel
  let summary: RoutineSummary
  let month: RoutineMonth
  let now: Date
  @State private var isOver = false

  var body: some View {
    let routine = summary.routine, isOpen = gym.row == routine.id && !routine.isWorkout, isDone = summary.today == .done
    VStack(alignment: .leading, spacing: 0) {
      HStack(spacing: 15) {
        Button { Task { await appState.deskLog(routine.id) } } label: { DeskRepeatMark(isOn: isDone) }.buttonStyle(.plain).accessibilityLabel(isDone ? "Take back \(routine.title)" : "Log \(routine.title)")
        VStack(alignment: .leading, spacing: 1) {
          if isOpen {
            DeskNaming(was: routine.title, prompt: "Its name", style: DeskText.style(15), isBare: true, takesFocus: false, done: rename, leave: {}).padding(.leading, -9).frame(height: 21)
          } else {
            Text(verbatim: routine.title).look(DeskText.style(15)).foregroundStyle(DeskLook.ink)
          }
          Text(verbatim: note).look(DeskText.detail).foregroundStyle(DeskLook.dim)
        }
        .lineLimit(1)
        .frame(maxWidth: .infinity, alignment: .leading)
        DeskMonth(month: month)
        Text(verbatim: summary.weekProgress.map { "\($0.done) of \($0.target)" } ?? (summary.streak > 0 ? summary.streakLabel : summary.wasReset ? "" : "New")).look(DeskText.detail).monospacedDigit().foregroundStyle(DeskLook.mid).lineLimit(1).frame(width: 58, alignment: .trailing)
        Group { if routine.isWorkout { SerenityIconView(.forward, size: 16).foregroundStyle(DeskLook.dim) } else { Color.clear } }.frame(width: 16, height: 16)
      }
      .padding(.horizontal, 14)
      .frame(minHeight: 74)
      .contentShape(Rectangle())
      .onTapGesture { withAnimation(SerenityLook.Motion.ease(0.36)) { if routine.isWorkout { gym.enter(routine.id) } else { gym.row = isOpen ? nil : routine.id } } }
      if isOpen {
        HStack(spacing: 6) {
          DeskOften(id: "r-\(routine.id)", schedule: routine.schedule, part: routine.timeOfDay, isFilled: true) { often in change("\(routine.title), \(DeskGymWords.often(often).lowercased())") { $0.schedule = often } } at: { part in change("\(routine.title), \(DeskWords.part(part).lowercased())") { $0.timeOfDay = part } }
          Spacer(minLength: 0)
          actions(isDone: isDone)
          DeskIconButton(icon: .bin, label: "Delete \(routine.title)", size: 30, hint: "Delete") { gym.row = nil; Task { await appState.undoable("Deleted \(routine.title)", [.routine(routine.id)]) { await appState.deleteRoutine(id: routine.id) } } }
          Button("Close") { withAnimation(SerenityLook.Motion.ease(0.3)) { gym.row = nil } }.buttonStyle(DeskQuietStyle(look: .filled))
        }
        .padding(EdgeInsets(top: 0, leading: 47, bottom: 14, trailing: 14))
        .transition(.opacity)
      }
    }
    .background(isOpen ? DeskLook.raised : isOver ? DeskLook.hover : .clear, in: RoundedRectangle(cornerRadius: 11, style: .continuous))
    .overlay(RoundedRectangle(cornerRadius: 11, style: .continuous).strokeBorder(isOpen ? DeskLook.hairline : .clear, lineWidth: 1).allowsHitTesting(false))
    .deskHover($isOver)
    .contextMenu {
      actions(isDone: isDone)
      if !routine.isWorkout { Button("Make it a workout") { gym.row = nil; Task { await appState.undoable("\(routine.title) is a workout now", [.routine(routine.id)]) { await appState.setRoutineKind(id: routine.id, kind: .workout) } } } }
      Button("Delete") { gym.row = nil; Task { await appState.undoable("Deleted \(routine.title)", [.routine(routine.id)]) { await appState.deleteRoutine(id: routine.id) } } }
    }
    .accessibilityElement(children: .contain)
    .accessibilityAction(named: "Open") { if routine.isWorkout { gym.enter(routine.id) } else { gym.row = routine.id } }
  }

  @ViewBuilder
  private func actions(isDone: Bool) -> some View {
    let routine = summary.routine, isSkipped = summary.today == .skipped
    if !isDone { Button(isSkipped ? "Do it today after all" : "Not today") { Task { await appState.undoable(isSkipped ? "\(routine.title) is on for today" : "\(routine.title), not today. It does not break the run", [.routine(routine.id)]) { await appState.toggleRoutineSkip(id: routine.id) } } }.buttonStyle(DeskQuietStyle()) }
    Button("Archive") { gym.row = nil; Task { await appState.undoable("Archived \(routine.title)", [.routine(routine.id)]) { await appState.setRoutineArchived(id: routine.id, archived: true) } } }.buttonStyle(DeskQuietStyle())
  }

  private var note: String {
    let routine = summary.routine
    if summary.today == .skipped { return "Not today" }
    guard routine.isWorkout else { return "\(DeskGymWords.often(routine.schedule)), \(DeskWords.part(routine.timeOfDay).lowercased())" }
    if let line = appState.workoutRowSummary(routineId: routine.id, now: now), appState.todayWorkout(routineId: routine.id, now: now)?.hasSets == true { return summary.today == .done ? "\(line), done today" : line }
    guard let session = appState.sessionToday(routineId: routine.id, now: now), !session.exercises.isEmpty else { return "No plan yet" }
    switch routine.timeOfDay {
    case .morning: return "\(session.name) this morning"
    case .afternoon: return "\(session.name) this afternoon"
    case .evening: return "\(session.name) this evening"
    case .anytime: return "Next, \(session.name)"
    }
  }

  private func rename(_ name: String) {
    let name = name.trimmingCharacters(in: .whitespacesAndNewlines)
    if !name.isEmpty, name != summary.routine.title { change("Renamed to \(name)") { $0.title = name } }
  }

  private func change(_ message: String, _ edit: (inout RoutineEntity) -> Void) {
    guard var routine = appState.routine(id: summary.id) else { return }
    edit(&routine)
    let changed = routine
    Task { await appState.undoable(message, [.routine(changed.id)]) { await appState.updateRoutine(changed) } }
  }
}

private struct DeskMonth: View {
  let month: RoutineMonth
  @State private var shown = false
  @Environment(\.accessibilityReduceMotion) private var reduceMotion

  var body: some View {
    HStack(spacing: 11) {
      ForEach(0..<4, id: \.self) { week in
        HStack(spacing: 3) {
          ForEach(Array(month.days.enumerated()).filter { $0.offset / 7 == week }, id: \.offset) { i, day in
            RoundedRectangle(cornerRadius: 3, style: .continuous).fill(ground(day)).frame(width: 10, height: 22)
              .overlay { if day.isToday { RoundedRectangle(cornerRadius: 5.5, style: .continuous).strokeBorder(DeskLook.ink.opacity(0.26), lineWidth: 1.5).padding(-3) } }
              .scaleEffect(shown ? 1 : 0.3)
              .opacity(shown ? 1 : 0)
              .animation(SerenityLook.Motion.calm(SerenityLook.Motion.ease(0.34).delay(0.06 + Double(i) * 0.013), reduceMotion), value: shown)
          }
        }
      }
    }
    .onAppear { shown = true }
    .accessibilityElement()
    .accessibilityLabel("Kept on \(month.days.filter { $0.mark == .done }.count) of the last 28 days")
  }

  private func ground(_ day: RoutineSummary.Bar) -> Color {
    guard day.mark == .done else { return day.mark == .skipped ? DeskLook.ink.opacity(0.24) : DeskLook.pressed }
    return day.isToday ? DeskLook.accent : DeskLook.ink.opacity(day.isBeforeThisWeek ? 0.52 : 1)
  }
}
