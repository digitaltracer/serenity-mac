import SwiftUI

// MARK: - Progress

/// Every lift with its line, one of them open with its weeks; under them the week's muscles and the visits.
struct DeskLifts: View {
  @Environment(\.deskIsTight) private var isTight
  @EnvironmentObject private var appState: AppState
  @ObservedObject var gym: DeskGymModel
  let routine: RoutineEntity
  let past: [WorkoutEntity]
  @State private var group: MuscleGroup?

  var body: some View {
    let today = appState.workoutDayKey(), all = WorkoutProgress.lifts(workouts: past, today: today), here = Set((gym.session(appState)?.exercises ?? []).map(\.key))
    // Tonight's lifts come first.
    let lifts = all.filter { here.contains($0.key) } + all.filter { !here.contains($0.key) }
    VStack(alignment: .leading, spacing: 0) {
      if lifts.isEmpty {
        Text("Your lifts show here after the first workout.").look(DeskText.field).foregroundStyle(DeskLook.mid).frame(maxWidth: .infinity).padding(.vertical, 44)
      }
      VStack(spacing: 0) {
        ForEach(lifts, id: \.key) { lift in DeskLiftRow(lift: lift, points: WorkoutProgress.weekly(lift.key, workouts: past, today: today), isFirst: lift.key == lifts.first?.key, isOpen: gym.lift == lift.key, today: today, open: { withAnimation(SerenityLook.Motion.ease(0.36)) { gym.lift = gym.lift == lift.key ? nil : lift.key } }, howTo: { gym.target = GymDetailTarget(key: lift.key, name: lift.name, kg: lift.heaviest.weight) }) }
      }
      .padding(.horizontal, -12)
      (isTight ? AnyLayout(VStackLayout(alignment: .leading, spacing: 30)) : AnyLayout(HStackLayout(alignment: .top, spacing: 30))) {
        muscles(MuscleWeek(workouts: past, today: today), today: today)
        visits(today).frame(width: isTight ? nil : 306)
      }
      .padding(.top, 34)
    }
  }

  private func muscles(_ week: MuscleWeek, today: String) -> some View {
    let start = WorkoutProgress.weekStart(of: today)
    let done = GymPlan.sets(past.filter { WorkoutProgress.weekStart(of: $0.day) == start }.flatMap(\.log.exercises).map { ($0.libraryId, $0.sets.count) }), plan = GymPlan.sets((routine.plan?.sessions ?? []).flatMap(\.exercises).map { ($0.libraryId, $0.sets) })
    return VStack(alignment: .leading, spacing: 0) {
      heading("Muscles this week")
      HStack(alignment: .center, spacing: 20) {
        HStack(spacing: 0) {
          ForEach([Float(0.3), .pi + 0.3], id: \.self) { yaw in MovementStand(clip: nil, levels: week.levels(group), yaw: yaw, foot: 8, head: 8).frame(width: 104, height: 232) }
        }
        .accessibilityHidden(true)
        VStack(alignment: .leading, spacing: 0) {
          ForEach(MuscleGroup.allCases.filter { (plan[$0] ?? 0) > 0 || (done[$0] ?? 0) > 0 }) { one in
            let have = done[one] ?? 0, want = plan[one] ?? 0
            Button { group = group == one ? nil : one } label: {
              VStack(alignment: .leading, spacing: 4) {
                HStack {
                  Text(verbatim: one.rawValue).foregroundStyle(group == one ? DeskLook.ink : DeskLook.mid)
                  Spacer(minLength: 6)
                  Text(verbatim: want > 0 ? "\(have) of \(want) sets" : "\(have) sets").monospacedDigit().foregroundStyle(DeskLook.dim)
                }
                .look(DeskText.detail)
                DeskBar(fraction: want > 0 ? Double(have) / Double(want) : 1)
              }
              .padding(.horizontal, 8).frame(height: 40)
              .background(group == one ? DeskLook.selected : .clear, in: RoundedRectangle(cornerRadius: 7, style: .continuous))
              .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityHint("Shows it on the body")
          }
        }
        .frame(maxWidth: .infinity)
      }
      if let text = group.flatMap(week.detail) { Text(verbatim: text).look(DeskText.detail).foregroundStyle(DeskLook.dim).padding(.top, 8) }
      if week.unknown > 0 { Text(verbatim: week.unknown == 1 ? "One set of your own exercises is not counted." : "\(week.unknown) sets of your own exercises are not counted.").look(DeskText.detail).foregroundStyle(DeskLook.dim).padding(.top, 8) }
    }
    .frame(maxWidth: .infinity, alignment: .leading)
  }

  private func visits(_ today: String) -> some View {
    let weeks = WorkoutProgress.visits(checks: appState.routineChecks, routineId: routine.id, today: today), most = max(weeks.map(\.count).max() ?? 0, target ?? 0, 1)
    return VStack(alignment: .leading, spacing: 0) {
      heading("Visits a week")
      HStack(alignment: .bottom, spacing: 7) {
        ForEach(Array(weeks.enumerated()), id: \.offset) { i, week in
          RoundedRectangle(cornerRadius: 4, style: .continuous).fill(i == weeks.count - 1 ? DeskLook.accent : week.count >= target ?? 1 ? DeskLook.ink.opacity(0.52) : DeskLook.pressed)
            .frame(height: max(4, Double(week.count) / Double(most) * 104))
            .help("Week of \(week.weekStart.formatted(.dateTime.day().month(.abbreviated))), \(week.count)")
            .accessibilityElement()
            .accessibilityLabel("Week of \(week.weekStart.formatted(.dateTime.day().month())), \(week.count)")
        }
      }
      .frame(height: 104, alignment: .bottom)
      .overlay(alignment: .bottom) {
        if let target { Path { $0.move(to: .zero); $0.addLine(to: CGPoint(x: 306, y: 0)) }.stroke(DeskLook.dim, style: StrokeStyle(lineWidth: 1, dash: [3, 4])).frame(height: 1).offset(y: -Double(target) / Double(most) * 104) }
      }
      HStack {
        Text(verbatim: weeks.first?.weekStart.formatted(.dateTime.day().month(.abbreviated)) ?? "")
        Spacer()
        Text(verbatim: "\(weeks.last?.count ?? 0)\(target.map { " of \($0)" } ?? "") this week")
      }
      .look(DeskText.small).foregroundStyle(DeskLook.dim).padding(.top, 8)
    }
  }

  private var target: Int? {
    switch routine.schedule {
    case .timesPerWeek(let n): n
    case .weekdays(let days): days.count
    case .daily: nil
    }
  }

  private func heading(_ text: String) -> some View { Text(verbatim: text).look(DeskText.nav).foregroundStyle(DeskLook.mid).padding(.bottom, 12).accessibilityAddTraits(.isHeader) }
}

private struct DeskLiftRow: View {
  @Environment(\.deskIsTight) private var isTight
  let lift: WorkoutProgress.LiftRow
  let points: [WorkoutProgress.WeekPoint]
  let isFirst: Bool
  let isOpen: Bool
  let today: String
  let open: () -> Void
  let howTo: () -> Void
  @State private var isOver = false

  var body: some View {
    VStack(alignment: .leading, spacing: 0) {
      Button(action: open) {
        HStack(spacing: 24) {
          VStack(alignment: .leading, spacing: 2) {
            Text(verbatim: lift.name).look(DeskText.row).foregroundStyle(DeskLook.ink)
            Text(verbatim: note).look(DeskText.detail).foregroundStyle(DeskLook.dim)
          }
          .lineLimit(1)
          .frame(maxWidth: .infinity, alignment: .leading)
          DeskLine(values: points.compactMap(\.weight), dot: isFirst ? DeskLook.accent : DeskLook.ink).frame(width: isTight ? 110 : 212, height: 50).opacity(isOpen ? 0 : 1)
          HStack(alignment: .firstTextBaseline, spacing: 7) {
            Text(verbatim: WorkoutFormat.weight(lift.heaviest.weight)).look(DeskText.style(28, .light, tracking: -0.03, figure: true)).monospacedDigit().foregroundStyle(DeskLook.ink)
            Text("kg").look(DeskText.detail).foregroundStyle(DeskLook.dim)
          }
          .frame(width: 128, alignment: .trailing)
        }
        .padding(.horizontal, 12)
        .frame(minHeight: 78)
        .contentShape(Rectangle())
      }
      .buttonStyle(.plain)
      .accessibilityElement(children: .combine)
      if isOpen {
        DeskWeeks(points: points).padding(.horizontal, 12)
        HStack {
          Text(verbatim: "Heaviest set of each week. Best so far \(WorkoutFormat.set(lift.heaviest)), last done \(WorkoutFormat.day(lift.lastDay, today: today)).").look(DeskText.detail).foregroundStyle(DeskLook.dim)
          Spacer(minLength: 12)
          Button("How to", action: howTo).buttonStyle(DeskQuietStyle(height: 28, padding: 8, text: DeskText.detail))
        }
        .padding(EdgeInsets(top: 8, leading: 12, bottom: 12, trailing: 6))
      }
    }
    .background(isOpen ? DeskLook.raised : isOver ? DeskLook.hover : .clear, in: RoundedRectangle(cornerRadius: 10, style: .continuous))
    .deskHover($isOver)
  }

  private var note: String {
    if lift.flatWeeks >= 3 { return "Steady for \(lift.flatWeeks) weeks" }
    if let change = lift.change, change != 0 { return "\(change > 0 ? "Up" : "Down") \(WorkoutFormat.weight(abs(change))) kg in 12 weeks" }
    return points.compactMap(\.weight).count == 1 ? "First time" : "Steady so far"
  }
}

/// A line through a few values, with its last one marked.
struct DeskLine: View {
  let values: [Double]
  var dot = DeskLook.ink

  var body: some View {
    GeometryReader { box in
      let low = values.min() ?? 0, range = max((values.max() ?? 0) - low, 0.001), isFlat = range < 0.01
      let at = values.enumerated().map { i, value in CGPoint(x: 6 + (values.count < 2 ? box.size.width - 12 : Double(i) / Double(values.count - 1) * (box.size.width - 12)), y: isFlat ? box.size.height / 2 : box.size.height - 10 - (value - low) / range * (box.size.height - 20)) }
      Path { $0.addLines(at) }.stroke(DeskLook.ink.opacity(0.5), style: StrokeStyle(lineWidth: 1.8, lineCap: .round, lineJoin: .round))
      if let last = at.last { Circle().fill(dot).frame(width: 8, height: 8).position(last) }
    }
    .accessibilityHidden(true)
  }
}

/// Twelve weeks of one lift. Pointing at a week says its weight.
private struct DeskWeeks: View {
  let points: [WorkoutProgress.WeekPoint]
  @State private var over: Int?

  var body: some View {
    let known = points.compactMap(\.weight), low = known.min() ?? 0, range = max((known.max() ?? 0) - low, 0.001), isFlat = range < 0.01
    GeometryReader { box in
      let wide = box.size.width - 24, tall = box.size.height - 48
      let at = points.indices.map { CGPoint(x: 12 + Double($0) / Double(max(points.count - 1, 1)) * wide, y: 24 + (isFlat ? tall / 2 : tall - ((points[$0].weight ?? low) - low) / range * tall)) }
      let shown = points.indices.filter { points[$0].weight != nil }
      Path { $0.addLines(shown.map { at[$0] }) }.stroke(DeskLook.ink.opacity(0.5), style: StrokeStyle(lineWidth: 1.8, lineCap: .round, lineJoin: .round))
      ForEach(shown, id: \.self) { i in
        let isLast = i == shown.last, isOver = over == i
        Circle().fill(isLast ? DeskLook.accent : DeskLook.ink).frame(width: isOver ? 10 : 7, height: isOver ? 10 : 7).position(at[i])
        // Beside its neighbours only where the weight changed, so that nothing is written twice.
        if isOver || (over == nil && (isLast || i == shown.first || points[i].weight != points[shown[(shown.firstIndex(of: i) ?? 1) - 1]].weight)) {
          Text(verbatim: WorkoutFormat.weight(points[i].weight ?? 0)).look(DeskText.small).monospacedDigit().foregroundStyle(isLast || isOver ? DeskLook.ink : DeskLook.mid).fixedSize().position(x: at[i].x, y: at[i].y - 15)
        }
      }
      ForEach(points.indices, id: \.self) { i in
        if i % 3 == 0 || i == points.count - 1 || over == i { Text(verbatim: points[i].weekStart.formatted(.dateTime.day().month(.abbreviated))).look(DeskText.style(11.5)).foregroundStyle(over == i ? DeskLook.ink : DeskLook.dim).fixedSize().position(x: min(max(at[i].x, 18), box.size.width - 18), y: box.size.height - 7).opacity(over != nil && over != i ? 0.4 : 1) }
      }
      Color.clear.contentShape(Rectangle()).onContinuousHover { phase in
        if case .active(let place) = phase { over = shown.min { abs(at[$0].x - place.x) < abs(at[$1].x - place.x) } } else { over = nil }
      }
    }
    .frame(height: 168)
    .accessibilityElement()
    .accessibilityLabel(points.compactMap { point in point.weight.map { "Week of \(point.weekStart.formatted(.dateTime.day().month())), \(WorkoutFormat.weight($0)) kg" } }.joined(separator: ". "))
  }
}

// MARK: - Workouts

/// Every workout as tall as the weight lifted. The chosen one shows what was done, and can be put right.
struct DeskPastWorkouts: View {
  @Environment(\.deskIsTight) private var isTight
  @EnvironmentObject private var appState: AppState
  @ObservedObject var gym: DeskGymModel
  let routine: RoutineEntity
  let past: [WorkoutEntity]

  var body: some View {
    let chosen = past.first { $0.id == gym.past } ?? past.first
    VStack(alignment: .leading, spacing: 0) {
      if past.isEmpty, gym.correction == nil {
        VStack(spacing: 14) {
          Text("Every workout you log shows here, as tall as the weight you lifted.").look(DeskText.field).foregroundStyle(DeskLook.mid)
          Button("Add a past workout") { add() }.buttonStyle(DeskQuietStyle(look: .filled))
        }
        .frame(maxWidth: .infinity).padding(.vertical, 44)
      } else {
        if !past.isEmpty, gym.correction == nil { bars(chosen) }
        if let correction = gym.correction {
          DeskCorrect(gym: gym, routine: routine, draft: correction).id(correction.id)
        } else if let chosen {
          facts(chosen).padding(.top, 26)
          detail(chosen).padding(.top, 22)
        }
      }
    }
  }

  private func bars(_ chosen: WorkoutEntity?) -> some View {
    let list = Array(past.reversed()), most = max(list.map(GymPlan.kilos).max() ?? 0, 1)
    return ScrollViewReader { scroller in
      ScrollView(.horizontal) {
        HStack(alignment: .bottom, spacing: 7) {
          ForEach(list) { workout in
            let isOn = workout.id == chosen?.id && gym.correction?.isNew != true, date = GoalReports.date(fromDayKey: workout.day) ?? Date()
            DeskPastBar(height: max(6, GymPlan.kilos(workout) / most * 118), label: date.formatted(.dateTime.day()), isOn: isOn) { gym.correction = nil; gym.past = workout.id }
              .frame(minWidth: 26, maxWidth: 74)
              .help("\(workout.sessionName ?? "Workout"), \(DeskGymWords.line(workout, today: appState.workoutDayKey()))")
              .accessibilityLabel("\(workout.sessionName ?? "Workout"), \(DeskGymWords.line(workout, today: appState.workoutDayKey()))")
              .accessibilityAddTraits(isOn ? .isSelected : [])
              .id(workout.id)
          }
        }
        .frame(height: 158, alignment: .bottom)
        .containerRelativeFrame(.horizontal, alignment: .leading) { length, _ in max(length, Double(list.count) * 33 - 7) }
      }
      .scrollIndicators(.never)
      .onAppear { if let chosen { scroller.scrollTo(chosen.id, anchor: .trailing) } }
    }
    .padding(.top, 6)
  }

  private func facts(_ workout: WorkoutEntity) -> some View {
    let kilos = GymPlan.kilos(workout), lifted = GymPlan.lifted(kilos), day = WorkoutFormat.day(workout.day, today: appState.workoutDayKey()).capitalizedFirst
    return HStack(alignment: .top, spacing: 20) {
      fact(workout.sessionName ?? "Workout", nil, day)
      if kilos > 0 { fact(lifted.number, lifted.unit, "lifted") } else { fact("\(workout.loggedSetCount)", nil, workout.loggedSetCount == 1 ? "set" : "sets") }
      if let minutes = GymPlan.minutes(of: workout) { fact("\(minutes)", "min", "long") } else { fact("\(workout.loggedSetCount)", nil, workout.loggedSetCount == 1 ? "set" : "sets") }
      if let bpm = workout.log.watch?.averageHeartRate { fact("\(Int(bpm.rounded()))", "bpm", "heart rate") } else { fact("\(workout.log.exercises.count { !$0.sets.isEmpty })", nil, "exercises") }
    }
  }

  private func fact(_ number: String, _ unit: String?, _ name: String) -> some View {
    VStack(alignment: .leading, spacing: 0) {
      HStack(alignment: .firstTextBaseline, spacing: 4) {
        Text(verbatim: number).look(DeskText.style(30, .light, tracking: -0.035, figure: true)).monospacedDigit().foregroundStyle(DeskLook.ink)
        if let unit { Text(verbatim: unit).look(DeskText.body).foregroundStyle(DeskLook.mid) }
      }
      .frame(height: 36)
      Text(verbatim: name).look(DeskText.detail).foregroundStyle(DeskLook.dim)
    }
    .lineLimit(1)
    .minimumScaleFactor(0.6)
    .frame(maxWidth: .infinity, alignment: .leading)
    .accessibilityElement(children: .combine)
  }

  private func detail(_ workout: WorkoutEntity) -> some View {
    (isTight ? AnyLayout(VStackLayout(alignment: .leading, spacing: 26)) : AnyLayout(HStackLayout(alignment: .top, spacing: 40))) {
      VStack(alignment: .leading, spacing: 0) {
        ForEach(workout.log.exercises.filter { !$0.sets.isEmpty }) { DeskSetsLine(exercise: $0) }
        if let numbers = workout.log.watch, numbers.trace == nil, numbers.zones?.isEmpty != false { DeskHeart(numbers: numbers) }
        if !workout.note.isEmpty { Text(verbatim: workout.note).look(DeskText.body).foregroundStyle(DeskLook.mid).padding(.top, 10) }
        HStack(spacing: 2) {
          Button("Correct") { gym.correction = WorkoutCorrection(workout) }
          Button("Delete") { gym.past = nil; Task { await appState.undoable("Deleted the workout. The day's tick stays", [.routine(routine.id)]) { await appState.deleteWorkout(id: workout.id) } } }
          Button("Add a past workout") { add() }
        }
        .buttonStyle(DeskQuietStyle(padding: 10))
        .padding(.leading, -10)
        .padding(.top, 12)
      }
      .frame(maxWidth: .infinity, alignment: .leading)
      if let numbers = workout.log.watch, numbers.trace != nil || numbers.zones?.isEmpty == false { DeskHeart(numbers: numbers).frame(width: isTight ? nil : 306) }
    }
  }

  private func add() {
    let taken = Set(past.map(\.day)), today = GoalReports.date(fromDayKey: appState.workoutDayKey()) ?? Date()
    let day = (1...60).lazy.compactMap { Calendar.current.date(byAdding: .day, value: -$0, to: today) }.map { RoutineDay.key(for: $0) }.first { !taken.contains($0) } ?? appState.workoutDayKey()
    gym.correction = appState.correction(routineId: routine.id, day: day, sessionId: gym.session(appState)?.id)
  }
}

private struct DeskPastBar: View {
  let height: Double
  let label: String
  let isOn: Bool
  let choose: () -> Void
  @State private var isOver = false

  var body: some View {
    Button(action: choose) {
      VStack(spacing: 7) {
        Spacer(minLength: 0)
        RoundedRectangle(cornerRadius: 5, style: .continuous).fill(isOn ? DeskLook.accent : isOver ? DeskLook.ink.opacity(0.34) : DeskLook.pressed).frame(height: height)
        Text(verbatim: label).look(DeskText.style(12)).monospacedDigit().foregroundStyle(isOn ? DeskLook.ink : DeskLook.dim).frame(height: 16)
      }
      .contentShape(Rectangle())
    }
    .buttonStyle(.plain)
    .deskHover($isOver)
    .animation(.easeOut(duration: 0.15), value: isOver || isOn)
  }
}

/// What the Watch measured: the rate through the workout, its zones, and how fast the heart came down.
private struct DeskHeart: View {
  let numbers: WatchWorkoutNumbers

  var body: some View {
    let zones = numbers.zones ?? [], longest = Double(max(1, zones.map(\.seconds).max() ?? 1))
    let facts = [numbers.peakHeartRate.map { "Peak \(Int($0.rounded()))" }, numbers.activeCalories.map { "\(Int($0.rounded())) kcal" }, numbers.recovery.map { "down \($0) bpm a minute after you stopped" }].compactMap { $0 }.joined(separator: ", ")
    VStack(alignment: .leading, spacing: 0) {
      if let trace = numbers.trace {
        GeometryReader { box in
          Path { path in for x in stride(from: 0.0, through: box.size.width, by: 2) { let point = CGPoint(x: x, y: box.size.height * (1 - GymPlan.heart(trace, at: x / box.size.width))); if x == 0 { path.move(to: point) } else { path.addLine(to: point) } } }
            .stroke(DeskLook.accent, style: StrokeStyle(lineWidth: 1.5, lineCap: .round, lineJoin: .round))
        }
        .frame(height: 58).padding(.bottom, 12).accessibilityHidden(true)
      }
      ForEach(Array(zones.enumerated()), id: \.offset) { _, zone in
        HStack(spacing: 10) {
          Text(verbatim: WorkoutFormat.zoneRange(zone)).frame(width: 84, alignment: .leading)
          DeskBar(fraction: Double(zone.seconds) / longest)
          Text(verbatim: WorkoutFormat.zoneTime(zone.seconds)).monospacedDigit().frame(width: 52, alignment: .trailing)
        }
        .look(DeskText.detail).foregroundStyle(DeskLook.mid).frame(height: 25).accessibilityElement(children: .combine)
      }
      if !facts.isEmpty { Text(verbatim: facts).look(DeskText.detail).foregroundStyle(DeskLook.dim).padding(.top, 8) }
    }
  }
}

// MARK: - Putting one right

/// The sets of one workout as fields. Nothing is stored until Save.
private struct DeskCorrect: View {
  @EnvironmentObject private var appState: AppState
  @ObservedObject var gym: DeskGymModel
  let routine: RoutineEntity
  let draft: WorkoutCorrection
  @State private var was: WorkoutCorrection
  @State private var date: Date

  init(gym: DeskGymModel, routine: RoutineEntity, draft: WorkoutCorrection) {
    (self.gym, self.routine, self.draft) = (gym, routine, draft)
    _was = State(initialValue: draft)
    _date = State(initialValue: GoalReports.date(fromDayKey: draft.workout.day) ?? Date())
  }

  var body: some View {
    let workout = draft.workout
    VStack(alignment: .leading, spacing: 0) {
      HStack(spacing: 10) {
        TextField("", text: Binding(get: { draft.workout.sessionName ?? "" }, set: { gym.correction?.workout.sessionName = $0.isEmpty ? nil : $0 }), prompt: Text("Name of the session").foregroundStyle(DeskLook.dim))
          .textFieldStyle(.plain).look(DeskText.opened).foregroundStyle(DeskLook.ink).accessibilityLabel("Name of the session")
        if was.isNew {
          DeskChip(id: "past-session", text: routine.plan?.session(id: workout.sessionId)?.name ?? "No session") {
            VStack(spacing: 0) {
              ForEach(routine.plan?.sessions ?? []) { one in DeskAct(one.name, isChosen: one.id == workout.sessionId) { start(one.id) } }
              DeskAct("No session", isChosen: workout.sessionId == nil) { start(nil) }
            }
          }
          DatePicker("Day", selection: $date, in: ...Date(), displayedComponents: .date).labelsHidden().fixedSize()
        } else {
          Text(verbatim: WorkoutFormat.day(workout.day, today: appState.workoutDayKey()).capitalizedFirst).look(DeskText.detail).foregroundStyle(DeskLook.dim)
        }
      }
      .frame(minHeight: 36)
      ForEach(workout.log.exercises) { exercise in sets(exercise) }
      Button { gym.picking = .past } label: { HStack(spacing: 7) { SerenityIconView(.plus, size: 15).foregroundStyle(DeskLook.accent); Text("Add an exercise") } }.buttonStyle(DeskQuietStyle(padding: 8)).padding(.leading, -8).padding(.top, 8)
      TextField("", text: Binding(get: { draft.workout.note }, set: { gym.correction?.workout.note = $0 }), prompt: Text("A note").foregroundStyle(DeskLook.dim), axis: .vertical).textFieldStyle(.plain).look(DeskText.body).foregroundStyle(DeskLook.ink).padding(.top, 12).accessibilityLabel("A note")
      HStack(spacing: 6) {
        Button("Save") { let kept = draft; gym.correction = nil; gym.past = kept.workout.id; if was.isNew || kept != was { Task { await appState.save(kept) } } }
          .buttonStyle(DeskQuietStyle(look: .strong)).disabled(!draft.canSave).keyboardShortcut("s", modifiers: .command)
        Button("Cancel") { gym.correction = nil }.buttonStyle(DeskQuietStyle(look: .faint, padding: 10))
        if was.isNew { Text("Take out what you did not do. The day's tick stays as it is.").look(DeskText.detail).foregroundStyle(DeskLook.dim).padding(.leading, 6) }
      }
      .padding(.top, 18)
    }
    .padding(EdgeInsets(top: 12, leading: 18, bottom: 16, trailing: 18))
    .background(DeskLook.raised, in: RoundedRectangle(cornerRadius: 12, style: .continuous))
    .onChange(of: date) { _, _ in start(draft.workout.sessionId) }
  }

  private func start(_ sessionId: String?) {
    let next = appState.correction(routineId: routine.id, day: RoutineDay.key(for: date), sessionId: sessionId)
    // A day that has a workout is not written over.
    guard next.isNew else { return appState.showToast("That day already has a workout") }
    gym.correction = next
  }

  private func sets(_ exercise: LoggedExercise) -> some View {
    let hasWeight = GymPlan.takesWeight(exercise.libraryId)
    return HStack(alignment: .top, spacing: 14) {
      Text(verbatim: exercise.name).look(DeskText.body).foregroundStyle(DeskLook.ink).lineLimit(2).frame(width: 178, alignment: .leading).padding(.top, 7)
      SerenityFlowLayout(spacing: 6) {
        ForEach(Array(exercise.sets.enumerated()), id: \.offset) { i, set in
          HStack(spacing: 3) {
            if hasWeight || set.weight > 0 {
              DeskNumber(value: set.weight, name: "Weight of set \(i + 1), in kg", step: 2.5, width: 33) { kg in gym.correction?.set(i, of: exercise.id) { $0.weight = kg } }
              Text("kg ×").look(DeskText.small).foregroundStyle(DeskLook.dim)
            }
            DeskNumber(value: Double(set.reps), name: "Repeats of set \(i + 1)", width: 20) { reps in gym.correction?.set(i, of: exercise.id) { $0.reps = Int(reps) } }
            if !hasWeight, set.weight == 0 { Text("reps").look(DeskText.small).foregroundStyle(DeskLook.dim) }
            Button { gym.correction?.removeSet(i, of: exercise.id) } label: { SerenityIconView(.close, size: 11).foregroundStyle(DeskLook.dim).frame(width: 17, height: 28).contentShape(Rectangle()) }.buttonStyle(.plain).accessibilityLabel("Take out set \(i + 1) of \(exercise.name)")
          }
          .padding(.leading, 3)
          .frame(height: 32)
          .background(DeskLook.panel, in: RoundedRectangle(cornerRadius: 7, style: .continuous))
        }
        DeskIconButton(icon: .plus, label: "Add a set of \(exercise.name)", size: 32, iconSize: 14) { gym.correction?.addSet(exercise.id) }
      }
      .frame(maxWidth: .infinity, alignment: .leading)
      DeskIconButton(icon: .bin, label: "Take out \(exercise.name)", size: 32, iconSize: 16) { gym.correction?.remove(exercise.id) }.padding(.trailing, -8)
    }
    .padding(.vertical, 7)
    .overlay(alignment: .top) { DeskLook.hairline.frame(height: 1) }
  }
}
