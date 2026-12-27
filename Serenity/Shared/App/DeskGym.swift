import SwiftUI

/// One workout routine: tonight, its plan, how the lifts grow, and every workout done.
struct DeskGymPage: View {
  @EnvironmentObject private var appState: AppState
  @EnvironmentObject private var desk: DeskModel
  @ObservedObject var gym: DeskGymModel
  let routine: RoutineEntity
  @Environment(\.accessibilityReduceMotion) private var reduceMotion

  private func calm(_ animation: Animation) -> Animation? { SerenityLook.Motion.calm(animation, reduceMotion) }

  var body: some View {
    let past = appState.workouts(routineId: routine.id).filter(WorkoutLogic.happened)
    VStack(alignment: .leading, spacing: 0) {
      VStack(alignment: .leading, spacing: 0) {
        head(past)
        DeskTiles(tiles: tiles(past), selected: gym.face.rawValue) { id in withAnimation(calm(SerenityLook.Motion.ease(0.36))) { gym.turn(to: DeskGymModel.Face(rawValue: id) ?? .now) } }.padding(.top, 20)
      }
      .padding(EdgeInsets(top: 30, leading: DeskPage.edge, bottom: 0, trailing: DeskPage.edge))
      .deskColumn()
      Group {
        switch gym.face {
        case .now: scrolling { DeskTonight(gym: gym, routine: routine, past: past) }
        case .plan: DeskPlanFace(gym: gym, past: past).padding(EdgeInsets(top: 20, leading: DeskPage.edge, bottom: 0, trailing: DeskPage.edge)).deskColumn()
        case .lift: scrolling { DeskLifts(gym: gym, routine: routine, past: past) }
        case .past: scrolling { DeskPastWorkouts(gym: gym, routine: routine, past: past) }
        }
      }
      .transition(.opacity.combined(with: .offset(x: 22)))
      .id(gym.face)
    }
    .frame(maxHeight: .infinity, alignment: .top)
    .onAppear { gym.follow(appState) }
    .onChange(of: routine) { _, _ in gym.follow(appState) }
  }

  private func scrolling<Content: View>(@ViewBuilder _ content: () -> Content) -> some View {
    ScrollView { content().padding(EdgeInsets(top: 20, leading: DeskPage.edge, bottom: 60, trailing: DeskPage.edge)).deskColumn() }.scrollIndicators(.never)
      .overlay(alignment: .top) { LinearGradient(colors: [DeskLook.panel, DeskLook.panel.opacity(0)], startPoint: .top, endPoint: .bottom).frame(height: 18).allowsHitTesting(false) }
  }

  // MARK: Above the tiles

  private func head(_ past: [WorkoutEntity]) -> some View {
    let today = appState.todayWorkout(routineId: routine.id), isDone = today.map { $0.isFinished || ($0.log.watch != nil && !$0.hasSets) } ?? false, session = gym.session(appState)
    let minutes = isDone ? today.flatMap(GymPlan.minutes(of:)) : session.map { GymPlan.minutes($0, workouts: past) }
    let isSkipped = appState.routineSummaries().first { $0.id == routine.id }?.today == .skipped
    return HStack(alignment: .bottom, spacing: 20) {
      VStack(alignment: .leading, spacing: 0) {
        DeskBack(name: "Routines") { withAnimation(calm(SerenityLook.Motion.ease(0.36))) { gym.leave() } }
        HStack(spacing: 6) {
          if gym.renames == .workout {
            DeskNaming(was: routine.title, prompt: "Name of the workout", style: DeskText.style(24, .semibold, tracking: -0.018), done: rename, leave: { gym.renames = nil }).frame(width: 320).padding(.leading, -9)
          } else {
            Text(verbatim: routine.title).look(DeskText.title).foregroundStyle(DeskLook.ink).lineLimit(1).accessibilityAddTraits(.isHeader)
            DeskDots(id: "gym-more", label: "More for \(routine.title)") {
              VStack(spacing: 0) {
                DeskAct("Rename") { gym.renames = .workout }
                DeskAct(isSkipped ? "Do it today after all" : "Not today") { Task { await appState.undoable(isSkipped ? "Back on today" : "\(routine.title), not today. It does not break the run", [.routine(routine.id)]) { await appState.toggleRoutineSkip(id: routine.id) } } }
                DeskAct("Make it a check-off") { gym.leave(); Task { await appState.undoable("\(routine.title) is a check-off now. Its workouts stay", [.routine(routine.id)]) { await appState.setRoutineKind(id: routine.id, kind: .standard) } } }
                DeskAct("Archive") { gym.leave(); Task { await appState.undoable("Archived \(routine.title)", [.routine(routine.id)]) { await appState.setRoutineArchived(id: routine.id, archived: true) } } }
                DeskAct("Delete workout") { gym.leave(); Task { await appState.undoable("Deleted \(routine.title)", [.routine(routine.id)]) { await appState.deleteRoutine(id: routine.id) } } }
              }
            }
          }
        }
        .frame(height: 32)
      }
      .frame(maxWidth: .infinity, alignment: .leading)
      DeskFigure(line: isDone ? "\(today?.sessionName ?? routine.title), done today" : isSkipped ? "Not today" : session.map { $0.exercises.isEmpty ? "Nothing planned yet" : "\($0.name) \(when)" } ?? "Nothing planned yet", number: minutes.map { "\($0)" } ?? "\(today?.loggedSetCount ?? 0)", unit: minutes == nil ? "sets" : "min")
    }
    .frame(height: 64, alignment: .bottom)
  }

  /// Never an hour: a routine only knows its part of the day.
  private var when: String {
    switch routine.timeOfDay {
    case .morning: "this morning"
    case .afternoon: "this afternoon"
    case .evening: "this evening"
    case .anytime: "today"
    }
  }

  private func rename(_ name: String) {
    gym.renames = nil
    let name = name.trimmingCharacters(in: .whitespacesAndNewlines)
    guard !name.isEmpty, name != routine.title else { return }
    var updated = routine
    updated.title = name
    Task { await appState.undoable("Renamed to \(name)", [.routine(routine.id)]) { await appState.updateRoutine(updated) } }
  }

  private func tiles(_ past: [WorkoutEntity]) -> [DeskTile] {
    let today = appState.todayWorkout(routineId: routine.id), session = gym.session(appState), count = session?.exercises.count ?? 0, sessions = routine.plan?.sessions.count ?? 0
    let lifts = WorkoutProgress.lifts(workouts: past, today: appState.workoutDayKey()), here = Set((session?.exercises ?? []).map(\.key)), mine = lifts.filter { here.contains($0.key) }
    let lift = (mine.isEmpty ? lifts : mine).max { ($0.change ?? 0) < ($1.change ?? 0) }, change = lift?.change ?? 0, isDone = today?.isFinished == true
    let weeks = past.last.flatMap { GoalReports.date(fromDayKey: $0.day) }.map { max(1, Int((Date().timeIntervalSince($0) / 604_800).rounded(.up))) } ?? 0
    // A long name stands beside the figure above; here it would be cut.
    let isLong = (session?.name.count ?? 0) > 11
    return [
      DeskTile(id: "now", name: routine.timeOfDay == .evening ? "Tonight" : "Today", number: isDone ? "Done" : count == 0 ? "Free" : isLong ? "\(count)" : session?.name ?? "Free", unit: isDone ? "" : count == 0 ? "no plan" : isLong ? "exercises" : count == 1 ? "1 exercise" : "\(count) exercises"),
      DeskTile(id: "plan", name: "The plan", number: "\(sessions)", unit: sessions == 1 ? "session" : "sessions"),
      DeskTile(id: "lift", name: "Progress", number: change > 0 ? "+\(WorkoutFormat.weight(change))" : lift.map { WorkoutFormat.weight($0.heaviest.weight) } ?? "0", unit: lift.map { "kg \(GymPlan.shortName($0.name).lowercased())" } ?? "lifts"),
      DeskTile(id: "past", name: "Workouts", number: "\(past.count)", unit: past.count < 2 ? "" : weeks == 1 ? "in a week" : "in \(weeks) weeks"),
    ]
  }
}

/// The way back over a page's name.
struct DeskBack: View {
  let name: String
  let go: () -> Void
  @State private var isOver = false

  var body: some View {
    Button(action: go) {
      HStack(spacing: 1) { SerenityIconView(.back, size: 17); Text(verbatim: name).look(DeskText.nav) }
        .foregroundStyle(isOver ? DeskLook.ink : DeskLook.mid).frame(height: 24).contentShape(Rectangle())
    }
    .buttonStyle(.plain)
    .deskHover($isOver)
    .padding(.leading, -6)
    .accessibilityLabel("Back to \(name)")
  }
}

/// The large figure at the right of a page's head, with its unit.
struct DeskFigure: View {
  let line: String
  let number: String
  let unit: String

  var body: some View {
    HStack(alignment: .firstTextBaseline, spacing: 14) {
      Text(verbatim: line).look(DeskText.body).foregroundStyle(DeskLook.mid)
      HStack(alignment: .firstTextBaseline, spacing: 4) {
        Text(verbatim: number).look(DeskText.figure).monospacedDigit().foregroundStyle(DeskLook.ink).contentTransition(.numericText()).frame(height: 52)
        Text(verbatim: unit).look(DeskText.style(22, tracking: -0.02, figure: true)).foregroundStyle(DeskLook.mid)
      }
    }
    .lineLimit(1)
    .fixedSize()
    .offset(y: -2)
    .accessibilityElement(children: .combine)
  }
}

// MARK: - Tonight

struct DeskTonight: View {
  @EnvironmentObject private var appState: AppState
  @EnvironmentObject private var desk: DeskModel
  @ObservedObject var gym: DeskGymModel
  let routine: RoutineEntity
  let past: [WorkoutEntity]
  @Environment(\.accessibilityReduceMotion) private var reduceMotion

  var body: some View {
    let today = appState.todayWorkout(routineId: routine.id), list = gym.tonight(appState), session = gym.session(appState)
    if let today, today.isFinished || (today.log.watch != nil && !today.hasSets) {
      two { done(today) } stage: { stage(today.log.exercises.first { !$0.sets.isEmpty }.map { PlannedExercise(libraryId: $0.libraryId, name: $0.name, weight: $0.heaviestSet?.weight) } ?? session?.exercises.first) }
    } else if list.isEmpty {
      VStack(spacing: 14) {
        Text(verbatim: "\(session?.name ?? routine.title) has no exercises yet.").look(DeskText.field).foregroundStyle(DeskLook.mid)
        Button("Add exercises") { gym.turn(to: .plan) }.buttonStyle(DeskQuietStyle(look: .strong))
      }
      .frame(maxWidth: .infinity).padding(.vertical, 44)
    } else {
      let open = list.first { $0.id == gym.open } ?? list.first { $0.done < $0.sets.count } ?? list[0], ticked = list.contains { $0.done > 0 }
      two {
        VStack(alignment: .leading, spacing: 0) {
          VStack(spacing: 0) { ForEach(list) { item in row(item, isOpen: item.id == open.id) } }.padding(.horizontal, -12)
          HStack(spacing: 13) {
            Button(ticked ? "Log workout" : "Log as planned") {
              let id = session?.id
              gym.open = nil
              Task { await appState.logTonight(list, routineId: routine.id, sessionId: id); gym.changed = [:] }
            }
            .buttonStyle(DeskQuietStyle(look: .strong))
            Text(ticked ? "Only the sets you ticked are logged" : "Or tick sets as you do them").look(DeskText.detail).foregroundStyle(DeskLook.dim).lineLimit(1)
            Spacer(minLength: 0)
          }
          .padding(.top, 16)
          HStack(spacing: 14) {
            lastTime(session)
            Spacer(minLength: 0)
            if !ticked, today?.hasSets != true, (routine.plan?.sessions.count ?? 0) > 1 { others(session) }
          }
          .padding(.top, 20)
        }
      } stage: { stage(open.exercise, kg: (open.sets.first { !$0.isDone } ?? open.sets.last)?.weight) }
    }
  }

  private func two<Left: View, Right: View>(@ViewBuilder _ left: () -> Left, @ViewBuilder stage: () -> Right) -> some View {
    HStack(alignment: .top, spacing: 30) { left().frame(maxWidth: .infinity, alignment: .leading); stage().frame(width: 306) }
  }

  @ViewBuilder
  private func stage(_ exercise: PlannedExercise?, kg: Double? = nil) -> some View {
    if let exercise {
      let weight = kg ?? exercise.weight
      DeskStage(picked: PickedExercise(libraryId: exercise.libraryId, name: exercise.name), kg: weight) { gym.target = GymDetailTarget(libraryId: exercise.libraryId, name: exercise.name, kg: weight) }
    }
  }

  private func row(_ item: GymTonight, isOpen: Bool) -> some View {
    DeskTonightRow(item: item, isOpen: isOpen, note: note(item), open: { withAnimation(SerenityLook.Motion.calm(SerenityLook.Motion.ease(0.3), reduceMotion)) { gym.open = item.id } },
      tick: { at in withAnimation(SerenityLook.Motion.calm(SerenityLook.Motion.ease(0.3), reduceMotion)) { gym.tick(at, of: item, in: appState) } },
      change: { edit in var next = item; edit(&next); gym.change(next, in: appState) },
      swap: item.done == 0 ? { gym.picking = .tonight(item.exercise) } : nil)
  }

  private func note(_ item: GymTonight) -> String {
    let count = item.sets.count == 1 ? "1 set" : "\(item.sets.count) sets"
    if item.done > 0 { return "\(item.done) of \(count)" }
    if let from = item.swappedFrom { return "Instead of \(from)" }
    guard let kg = item.sets.first?.weight, kg > 0, let was = GymPlan.lastWeight(item.exercise.key, before: appState.workoutDayKey(), in: appState.workouts), was != kg else { return count }
    return "\(kg > was ? "Up" : "Down") from \(WorkoutFormat.weight(was)) kg"
  }

  private func others(_ session: WorkoutSession?) -> some View {
    DeskChip(id: "gym-other", text: "Something else", isQuiet: true) {
      VStack(spacing: 0) { ForEach(routine.plan?.sessions ?? []) { one in DeskAct(one.name, note: one.exercises.isEmpty ? "empty" : "\(GymPlan.minutes(one, workouts: past)) min", isChosen: one.id == session?.id) { gym.open = nil; gym.sessionId = one.id } } }
    }
  }

  @ViewBuilder
  private func lastTime(_ session: WorkoutSession?) -> some View {
    let day = appState.workoutDayKey()
    if let session, let last = past.first(where: { $0.day < day && $0.hasSets && $0.sessionId == session.id }) {
      Button { gym.turn(to: .past); gym.past = last.id } label: {
        HStack(spacing: 6) {
          Text(verbatim: "Last time on \(session.name.lowercased()): \(DeskGymWords.line(last, today: day))")
          SerenityIconView(.forward, size: 14)
        }
      }
      .buttonStyle(DeskQuietStyle(look: .faint, height: 28, padding: 0, text: DeskText.detail))
    }
  }

  private func done(_ workout: WorkoutEntity) -> some View {
    let lifted = GymPlan.lifted(GymPlan.kilos(workout)), facts = [GymPlan.minutes(of: workout).map { $0 == 1 ? "1 minute" : "\($0) minutes" }, GymPlan.kilos(workout) > 0 ? "\(lifted.number) \(lifted.unit == "t" ? "tonnes" : "kg")" : nil].compactMap { $0 }.joined(separator: ", ")
    let sessions = routine.plan?.sessions ?? [], next = sessions.count > 1 ? sessions.firstIndex { $0.id == workout.sessionId }.map { sessions[($0 + 1) % sessions.count].name } : nil
    return VStack(alignment: .leading, spacing: 0) {
      Text(verbatim: "\(workout.sessionName ?? routine.title) is done.\(facts.isEmpty ? "" : " \(facts.prefix(1).uppercased() + facts.dropFirst()).")").look(DeskText.style(26, .light, tracking: -0.02, figure: true)).foregroundStyle(DeskLook.ink).lineSpacing(3).padding(.top, 10)
      Text(verbatim: "Rest well.\(next.map { " Next time, \($0.lowercased())." } ?? "")").look(DeskText.body).foregroundStyle(DeskLook.dim).padding(.top, 8)
      VStack(spacing: 0) { ForEach(workout.log.exercises.filter { !$0.sets.isEmpty }) { DeskSetsLine(exercise: $0) } }.padding(.top, 20)
      Button("Correct it") { gym.turn(to: .past); gym.past = workout.id; gym.correction = WorkoutCorrection(workout) }.buttonStyle(DeskQuietStyle(padding: 0)).padding(.top, 10)
    }
  }
}

private struct DeskTonightRow: View {
  let item: GymTonight
  let isOpen: Bool
  let note: String
  let open: () -> Void
  let tick: (Int) -> Void
  let change: ((inout GymTonight) -> Void) -> Void
  let swap: (() -> Void)?
  @State private var isOver = false

  var body: some View {
    let hasWeight = GymPlan.takesWeight(item.exercise.libraryId), kg = item.sets.first?.weight ?? 0
    VStack(alignment: .leading, spacing: 0) {
      Button(action: open) {
        HStack(alignment: .firstTextBaseline, spacing: 12) {
          Text(verbatim: item.exercise.name).look(DeskText.row).foregroundStyle(DeskLook.ink).multilineTextAlignment(.leading).fixedSize(horizontal: false, vertical: true).layoutPriority(1)
          Text(verbatim: note).look(DeskText.detail).foregroundStyle(DeskLook.dim).lineLimit(2).multilineTextAlignment(.leading)
          Spacer(minLength: 0)
          Text(verbatim: kg > 0 ? "\(WorkoutFormat.weight(kg)) kg" : hasWeight ? "" : "Body").look(DeskText.nav).monospacedDigit().foregroundStyle(DeskLook.mid).lineLimit(1).fixedSize()
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 5)
        .frame(minHeight: 46)
        .contentShape(Rectangle())
      }
      .buttonStyle(.plain)
      .accessibilityAddTraits(isOpen ? .isSelected : [])
      if isOpen {
        VStack(spacing: 0) {
          ForEach(item.sets.indices, id: \.self) { i in
            DeskSetRow(number: i + 1, set: item.sets[i], hasWeight: hasWeight || kg > 0, step: item.exercise.weightStep, tick: { tick(i) }, weight: { kg in change { $0.set(i, weight: kg) } }, reps: { reps in change { $0.set(i, reps: reps) } })
          }
          HStack(spacing: 2) {
            Button("Add a set") { change { $0.sets.append(GymSet(weight: $0.sets.last?.weight ?? 0, reps: $0.sets.last?.reps ?? 10)) } }
            if item.sets.count > 1, item.sets.last?.isDone == false { Button("Take one away") { change { $0.sets.removeLast() } } }
            if let swap { Button("Swap for tonight", action: swap) }
            Spacer(minLength: 0)
          }
          .buttonStyle(DeskQuietStyle(look: .faint, height: 28, padding: 8, text: DeskText.detail))
          .padding(.leading, -8)
          .padding(.top, 2)
        }
        .padding(EdgeInsets(top: 0, leading: 12, bottom: 8, trailing: 12))
        .transition(.opacity)
      }
    }
    .background(isOpen ? DeskLook.raised : isOver ? DeskLook.hover : .clear, in: RoundedRectangle(cornerRadius: 10, style: .continuous))
    .deskHover($isOver)
  }
}

/// A set to tick, with its weight and repeats.
private struct DeskSetRow: View {
  let number: Int
  let set: GymSet
  let hasWeight: Bool
  let step: Double
  let tick: () -> Void
  let weight: (Double) -> Void
  let reps: (Int) -> Void
  @State private var isOver = false

  var body: some View {
    HStack(spacing: 12) {
      Button(action: tick) { DeskTick(isOn: set.isDone) }.buttonStyle(.plain).accessibilityLabel("Set \(number) \(set.isDone ? "not done" : "done")")
      Text(verbatim: "Set \(number)").look(DeskText.body).foregroundStyle(set.isDone ? DeskLook.dim : DeskLook.mid).frame(maxWidth: .infinity, alignment: .leading)
      if hasWeight { amount(set.weight, "kg", "Weight of set \(number), in kg", step, weight) }
      amount(Double(set.reps), set.reps == 1 ? "rep" : "reps", "Repeats of set \(number)", 1) { reps(Int($0)) }
    }
    .frame(height: 36)
    .contentShape(Rectangle())
    .deskHover($isOver)
  }

  private func amount(_ value: Double, _ unit: String, _ name: String, _ step: Double, _ set: @escaping (Double) -> Void) -> some View {
    HStack(spacing: 0) {
      DeskStep(sign: "−", name: "Less", isShown: isOver) { set(max(0, value - step)) }
      DeskNumber(value: value, name: name, step: step, width: 38, set: set)
      Text(verbatim: unit).look(DeskText.detail).foregroundStyle(DeskLook.dim).padding(.leading, 4).padding(.trailing, 3).frame(minWidth: unit == "kg" ? 0 : 34, alignment: .leading)
      DeskStep(sign: "+", name: "More", isShown: isOver) { set(value + step) }
    }
  }
}

/// "Barbell Squat    90 kg × 6, 6, 6, 5"
struct DeskSetsLine: View {
  let exercise: LoggedExercise
  var body: some View {
    HStack(alignment: .firstTextBaseline, spacing: 16) {
      Text(verbatim: exercise.name).look(DeskText.body).foregroundStyle(DeskLook.ink)
      Spacer(minLength: 0)
      Text(verbatim: WorkoutFormat.sets(exercise.sets)).look(DeskText.nav).monospacedDigit().foregroundStyle(DeskLook.mid).multilineTextAlignment(.trailing)
    }
    .frame(minHeight: 34)
    .accessibilityElement(children: .combine)
  }
}

enum DeskGymWords {
  /// "Sat 19 Dec, 56 min, 8.0 t"
  static func line(_ workout: WorkoutEntity, today: String) -> String {
    let kilos = GymPlan.kilos(workout), lifted = GymPlan.lifted(kilos)
    return [WorkoutFormat.day(workout.day, today: today), GymPlan.minutes(of: workout).map { "\($0) min" }, kilos > 0 ? "\(lifted.number) \(lifted.unit)" : nil].compactMap { $0 }.joined(separator: ", ")
  }

  static func often(_ schedule: RoutineSchedule) -> String {
    switch schedule {
    case .daily: "Every day"
    case .timesPerWeek(let n): n == 1 ? "Once a week" : n == 2 ? "Twice a week" : "\(n) times a week"
    case .weekdays(let days): days.sorted() == [2, 3, 4, 5, 6] ? "Weekdays" : days.sorted { ($0 + 5) % 7 < ($1 + 5) % 7 }.map { Calendar.current.shortStandaloneWeekdaySymbols[$0 - 1] }.joined(separator: ", ")
    }
  }
}

/// How often and when, as two small buttons with their menus.
struct DeskOften: View {
  let id: String
  let schedule: RoutineSchedule
  let part: RoutineTimeOfDay
  var isFilled = false
  let often: (RoutineSchedule) -> Void
  let at: (RoutineTimeOfDay) -> Void

  var body: some View {
    DeskChip(id: "\(id)-often", text: DeskGymWords.often(schedule), width: 224, isFilled: isFilled) {
      VStack(spacing: 0) {
        DeskAct("Every day", isChosen: schedule == .daily) { often(.daily) }
        DeskAct("Weekdays", isChosen: schedule == .weekdays([2, 3, 4, 5, 6])) { often(.weekdays([2, 3, 4, 5, 6])) }
        ForEach([5, 4, 3, 2, 1], id: \.self) { n in DeskAct(DeskGymWords.often(.timesPerWeek(n)), isChosen: schedule == .timesPerWeek(n)) { often(.timesPerWeek(n)) } }
        DeskDays(chosen: { if case .weekdays(let days) = schedule { days } else { [] } }(), set: { often(.weekdays($0)) }).padding(EdgeInsets(top: 6, leading: 6, bottom: 4, trailing: 6))
      }
    }
    DeskChip(id: "\(id)-part", text: DeskWords.part(part), width: 160, isFilled: isFilled) {
      VStack(spacing: 0) { ForEach([RoutineTimeOfDay.morning, .afternoon, .evening, .anytime], id: \.self) { one in DeskAct(DeskWords.part(one), isChosen: part == one) { at(one) } } }
    }
  }
}

/// The days of the week to choose from.
private struct DeskDays: View {
  @State var chosen: [Int]
  let set: ([Int]) -> Void

  var body: some View {
    HStack(spacing: 2) {
      ForEach((0..<7).map { (Calendar.current.firstWeekday - 1 + $0) % 7 + 1 }, id: \.self) { day in
        let isOn = chosen.contains(day)
        Button {
          let next = isOn ? chosen.filter { $0 != day } : (chosen + [day]).sorted()
          guard !next.isEmpty else { return }
          chosen = next
          set(next)
        } label: {
          Text(verbatim: Calendar.current.veryShortStandaloneWeekdaySymbols[day - 1]).look(DeskText.small).foregroundStyle(isOn ? DeskLook.panel : DeskLook.mid)
            .frame(maxWidth: .infinity, minHeight: 26).background(isOn ? DeskLook.ink : DeskLook.selected, in: RoundedRectangle(cornerRadius: 6, style: .continuous)).contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel(Calendar.current.standaloneWeekdaySymbols[day - 1])
        .accessibilityAddTraits(isOn ? .isSelected : [])
      }
    }
  }
}
