import SwiftUI

/// Goals: how each stands, and one opened in place to log, see its line, and change it.
struct DeskGoalsPage: View {
  private struct Line: Identifiable {
    let report: GoalReport
    /// Said once for each group.
    var heading: String?
    var id: DeskModel.Row { .goal(report.id) }
  }

  @EnvironmentObject private var appState: AppState
  @EnvironmentObject private var desk: DeskModel
  @Environment(\.accessibilityReduceMotion) private var reduceMotion
  @State private var new: GoalForm?
  /// Where a new goal is made, to bring it into sight.
  private static let adding = DeskModel.Row.goal("new")

  private func calm(_ animation: Animation) -> Animation? { SerenityLook.Motion.calm(animation, reduceMotion) }

  var body: some View {
    TimelineView(.everyMinute) { context in page(DeskNow.date(context.date)) }
  }

  private func page(_ now: Date) -> some View {
    let reports = appState.goalReports(now: now), lines = lines(reports)
    return DeskListPage(showsAdd: false) {
      head(reports)
    } list: {
      Group {
        ForEach(lines) { line in
          VStack(alignment: .leading, spacing: 0) {
            if let heading = line.heading { DeskHeading(heading, top: 24).padding(.horizontal, 14).padding(.bottom, -4) }
            DeskGoalLine(report: line.report, now: now)
          }
          .id(line.id)
          .transition(.opacity)
        }
        if lines.isEmpty { DeskNothing(text: "No goals yet. One that matters is enough.") }
        VStack(alignment: .leading, spacing: 2) {
          DeskHeading("Add a goal").padding(.horizontal, 14)
          adding.padding(.horizontal, 12)
        }
        .id(Self.adding)
      }
      .padding(.horizontal, DeskPage.rowEdge)
    }
    .animation(calm(SerenityLook.Motion.ease(0.42)), value: lines.map(\.id))
    .onChange(of: lines.map(\.id), initial: true) { _, ids in
      desk.rows = ids
      desk.loose = []
      if let selected = desk.selected, !ids.contains(selected) { desk.selected = nil }
    }
    .onChange(of: desk.open) { _, open in if open != nil { new = nil } }
  }

  private func head(_ reports: [GoalReport]) -> some View {
    let quiet = reports.filter { $0.isQuiet && $0.goal.status == .active }.count, counted = reports.filter(\.isCounted), onPace = counted.filter { !$0.isSlipping }.count
    let line = reports.isEmpty ? "What you are working toward" : quiet == 0 ? "Nothing has gone quiet" : "\(quiet) \(quiet == 1 ? "thing" : "things") went quiet"
    return DeskHeader(title: "Goals", line: line, figureLine: counted.isEmpty ? "" : "On pace", figure: counted.isEmpty ? "" : "\(onPace)", unit: counted.isEmpty ? "" : "of \(counted.count)") { EmptyView() }
  }

  private func lines(_ reports: [GoalReport]) -> [Line] {
    /// What still needs a source comes last.
    func kind(_ kind: GoalKind) -> [GoalReport] {
      let all = reports.filter { $0.kind == kind && $0.goal.status == .active }
      return all.filter { !$0.needsSetup } + all.filter(\.needsSetup)
    }
    let groups = [
      ("Every week or month", kind(.target)), ("By a day", kind(.outcome)), ("Keeping alive", kind(.area)),
      ("On hold", reports.filter { $0.goal.status == .paused }), ("Finished", reports.filter { $0.goal.status == .completed })
    ]
    return groups.flatMap { name, reports in reports.enumerated().map { Line(report: $1, heading: $0 == 0 ? name : nil) } }
  }

  // MARK: A new one

  @ViewBuilder
  private var adding: some View {
    if let form = new {
      DeskGoalForm(form: Binding(get: { new ?? form }, set: { new = $0 }), save: "Add goal", done: {
        new = nil
        Task { await appState.save(form) }
      }, cancel: { withAnimation(calm(SerenityLook.Motion.ease(0.3))) { new = nil } })
      .padding(EdgeInsets(top: 14, leading: 16, bottom: 16, trailing: 16))
      .background(DeskLook.raised, in: RoundedRectangle(cornerRadius: 12, style: .continuous))
      .transition(.opacity)
    } else {
      HStack(spacing: 8) {
        ForEach([GoalKind.outcome, .target, .area], id: \.self) { kind in
          DeskGoalKindButton(kind: kind) {
            desk.close()
            withAnimation(calm(SerenityLook.Motion.ease(0.3))) { new = GoalForm(kind: kind) }
            desk.focus = .own("goal-name")
            desk.reveal = Self.adding
          }
        }
      }
      .fixedSize(horizontal: false, vertical: true)
    }
  }
}

private struct DeskGoalKindButton: View {
  let kind: GoalKind
  let choose: () -> Void
  @State private var isOver = false

  var body: some View {
    Button(action: choose) {
      VStack(alignment: .leading, spacing: 2) {
        Text(GoalForm.title(kind)).look(DeskText.row).foregroundStyle(DeskLook.ink)
        Text(GoalForm.example(kind)).look(DeskText.detail).foregroundStyle(DeskLook.dim)
      }
      .multilineTextAlignment(.leading)
      .padding(.vertical, 13).padding(.horizontal, 15)
      .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
      .background(isOver ? DeskLook.pressed : DeskLook.raised, in: RoundedRectangle(cornerRadius: 10, style: .continuous))
      .contentShape(Rectangle())
    }
    .buttonStyle(.plain)
    .deskHover($isOver)
    .animation(.easeOut(duration: 0.15), value: isOver)
    .accessibilityElement(children: .combine)
    .accessibilityAddTraits(.isButton)
  }
}

// MARK: - One goal

/// "24 of 40 km", the number large.
struct DeskGoalFigure: View {
  let report: GoalReport
  var size: CGFloat = 28

  var body: some View {
    let unit = report.isMoney ? "" : report.unit, isFinished = report.goal.status == .completed
    HStack(alignment: .firstTextBaseline, spacing: 7) {
      Text(verbatim: "\(report.isMoney ? report.unit : "")\(GoalReport.number(report.current))").look(DeskText.style(size, .light, tracking: -0.03, figure: true)).monospacedDigit().foregroundStyle(DeskLook.ink).contentTransition(.numericText())
      Text(verbatim: isFinished ? unit : ["of \(GoalReport.number(report.target))", unit].filter { !$0.isEmpty }.joined(separator: " ")).look(DeskText.detail).foregroundStyle(DeskLook.dim)
    }
    .lineLimit(1)
    .fixedSize()
    .accessibilityElement(children: .combine)
  }
}

/// Four weeks, a square a day, today last.
struct DeskGoalDays: View {
  let days: [Int]
  var isLarge = false

  var body: some View {
    HStack(spacing: isLarge ? 4 : 2) {
      ForEach(Array(days.enumerated()), id: \.offset) { i, count in
        RoundedRectangle(cornerRadius: isLarge ? 5 : 2, style: .circular)
          .fill(count == 0 ? DeskLook.pressed : i == days.count - 1 && isLarge ? DeskLook.accent : DeskLook.ink.opacity(count > 1 ? 0.82 : 0.56))
          .frame(height: isLarge ? 44 : 16)
      }
    }
    .accessibilityElement()
    .accessibilityLabel("Something on \(days.filter { $0 > 0 }.count) of the last \(days.count) days")
  }
}

private struct DeskGoalLine: View {
  let report: GoalReport
  let now: Date
  @EnvironmentObject private var appState: AppState
  @EnvironmentObject private var desk: DeskModel
  @Environment(\.accessibilityReduceMotion) private var reduceMotion
  @State private var name = ""
  @State private var isIn = false

  private var row: DeskModel.Row { .goal(report.id) }
  private var isOpen: Bool { desk.open == row }
  private var isFinished: Bool { report.goal.status == .completed }
  private var logs: Bool { report.isManual && report.kind != .area && report.goal.status == .active && !report.isPaused && !report.needsSetup }
  private var nameField: DeskFieldID { .own("goal-\(report.id)") }

  var body: some View {
    DeskRowGround(row: row) { _ in
      VStack(alignment: .leading, spacing: 0) {
        line
          .padding(.horizontal, 14)
          .frame(minHeight: isOpen ? 62 : 58)
          .contentShape(Rectangle())
          .onTapGesture(perform: turn)
          .accessibilityElement(children: .contain)
          .accessibilityAction(named: isOpen ? "Close" : "Open", turn)
          .contextMenu { menu }
        if isOpen {
          DeskGoalDetail(report: report, now: now)
            .padding(EdgeInsets(top: 0, leading: 14, bottom: 14, trailing: 14))
            .transition(.opacity)
        }
      }
    }
    .onAppear { withAnimation(SerenityLook.Motion.calm(SerenityLook.Motion.ease(0.7), reduceMotion)) { isIn = true } }
    .onChange(of: isOpen, initial: true) { _, open in if open { name = report.goal.title } else if !name.isEmpty { keepName() } }
    .onChange(of: report.goal.title) { _, now in name = now }
    .onChange(of: desk.focus) { was, now in if was == nameField, now != was { keepName() } }
  }

  @Environment(\.deskIsTight) private var isTight

  private var line: some View {
    HStack(spacing: isTight ? 14 : 22) {
      VStack(alignment: .leading, spacing: 1) {
        if isOpen {
          DeskField(id: nameField, text: $name, focus: $desk.focus, placeholder: "Name of the goal", style: DeskText.style(18, .medium, tracking: -0.012), lineHeight: 26, key: { key in
            guard key == .enter else { return false }
            desk.focus = nil
            return true
          })
        } else {
          Text(verbatim: report.goal.title).look(DeskText.row).foregroundStyle(DeskLook.ink).lineLimit(2)
        }
        Text(verbatim: report.standing).look(DeskText.detail).foregroundStyle(report.isQuiet && report.goal.status == .active ? DeskLook.late : DeskLook.dim).lineLimit(isTight ? 2 : 1)
      }
      .padding(.vertical, 8)
      .frame(maxWidth: .infinity, alignment: .leading)
      if !isFinished {
        if report.kind == .area {
          DeskGoalDays(days: report.activityDays).frame(width: isTight ? 104 : 176)
        } else if !report.needsSetup {
          DeskBar(fraction: isIn || reduceMotion ? report.fraction : 0, expected: report.isPaused || report.goal.status == .paused ? nil : report.expectedFraction).frame(width: isTight ? 90 : 176)
        }
      }
      Group {
        if report.kind != .area, !report.needsSetup { DeskGoalFigure(report: report, size: 24) } else { Color.clear.frame(height: 1) }
      }
      .frame(minWidth: 132, alignment: .trailing)
      .fixedSize(horizontal: true, vertical: false)
      Group {
        if logs {
          Button("+\(GoalReport.number(report.quickAmount))") { Task { await appState.deskCheckIn(report, amount: report.quickAmount) } }
            .buttonStyle(DeskQuietStyle(look: .filled, minWidth: 62))
            .accessibilityLabel("Log \(report.said(report.quickAmount)) for \(report.goal.title)")
        } else {
          Color.clear.frame(height: 1)
        }
      }
      .frame(minWidth: 62)
      .fixedSize(horizontal: true, vertical: false)
    }
  }

  @ViewBuilder
  private var menu: some View {
    let goal = report.goal
    Button(isOpen ? "Close" : "Open", action: turn)
    if logs { Button("Log \(report.said(report.quickAmount))") { Task { await appState.deskCheckIn(report, amount: report.quickAmount) } } }
    Divider()
    if report.kind == .target, goal.status == .active, !report.needsSetup { Button(report.isPaused ? "Resume" : "Pause this week") { Task { await appState.deskTurnPause(report) } } }
    if goal.status == .active {
      if report.kind != .target { Button("Finished") { Task { await appState.deskSetGoal(goal, to: .completed) } } }
      Button("Put on hold") { Task { await appState.deskSetGoal(goal, to: .paused) } }
    } else {
      Button(goal.status == .paused ? "Pick it up again" : "Open again") { Task { await appState.deskSetGoal(goal, to: .active) } }
    }
    Divider()
    Button("Delete", role: .destructive) { Task { await appState.deskDeleteGoal(goal.id) } }
  }

  private func turn() {
    withAnimation(SerenityLook.Motion.calm(SerenityLook.Motion.ease(0.3), reduceMotion)) { if isOpen { desk.close() } else { desk.show(row) } }
  }

  private func keepName() {
    let typed = name.trimmingCharacters(in: .whitespacesAndNewlines), goal = report.goal
    guard typed != goal.title, appState.goals.contains(where: { $0.id == goal.id }) else { return }
    guard !typed.isEmpty else { return name = goal.title }
    Task { await appState.changeGoal(goal, "Renamed to \(typed)") { $0.title = typed } }
  }
}

private struct DeskGoalDetail: View {
  let report: GoalReport
  let now: Date
  @EnvironmentObject private var appState: AppState
  @EnvironmentObject private var desk: DeskModel
  @Environment(\.accessibilityReduceMotion) private var reduceMotion
  @State private var amount = ""
  @State private var note = ""
  @State private var why: String
  @State private var target: String
  /// Everything about the goal, while it is changed here.
  @State private var form: GoalForm?

  init(report: GoalReport, now: Date) {
    self.report = report
    self.now = now
    _why = State(initialValue: report.goal.description ?? "")
    _target = State(initialValue: GoalReport.format(report.target))
  }

  private var goal: GoalEntity { report.goal }
  private var isActive: Bool { goal.status == .active }
  private var whyField: DeskFieldID { .own("why-\(goal.id)") }
  private var targetField: DeskFieldID { .own("target-\(goal.id)") }
  private var amountField: DeskFieldID { .own("amount-\(goal.id)") }
  private var noteField: DeskFieldID { .own("note-\(goal.id)") }

  var body: some View {
    VStack(alignment: .leading, spacing: 0) {
      if let form {
        DeskGoalForm(form: Binding(get: { self.form ?? form }, set: { self.form = $0 }), save: "Save", named: false, done: {
          self.form = nil
          Task { await appState.save(form) }
        }, cancel: { change(to: nil) })
        .padding(.top, 2)
      } else {
        content
      }
    }
    .onChange(of: desk.focus) { was, now in
      guard was != now else { return }
      if was == whyField { keepWhy() }
      if was == targetField { keepTarget() }
    }
    .onDisappear {
      keepWhy()
      keepTarget()
    }
    .onChange(of: goal.description) { why = goal.description ?? "" }
    .onChange(of: report.target) { target = GoalReport.format(report.target) }
  }

  @ViewBuilder
  private var content: some View {
    if report.needsSetup {
      words("Pick what moves it: amounts you log, a routine you keep, or tasks in a project.")
      Button("Choose what counts") { change(to: GoalForm(goal: goal)) }.buttonStyle(DeskQuietStyle(look: .strong, height: 32, padding: 14)).padding(.top, 12)
    } else if goal.status != .completed {
      if report.kind == .area { days } else { line }
      if isActive, !report.isPaused { logging }
    }
    checkIns
    DeskField(id: whyField, text: $why, focus: $desk.focus, placeholder: "Why it matters", lineHeight: 22, color: DeskLook.mid).padding(.top, 10)
    foot.padding(.top, 14)
  }

  private func change(to form: GoalForm?) {
    withAnimation(SerenityLook.Motion.calm(SerenityLook.Motion.ease(0.3), reduceMotion)) { self.form = form }
  }

  private func words(_ text: String) -> some View {
    Text(verbatim: text).look(DeskText.body).lineSpacing(3).foregroundStyle(DeskLook.mid).fixedSize(horizontal: false, vertical: true)
  }

  // MARK: How it goes

  @ViewBuilder
  private var line: some View {
    if let chart = GoalChart(report, now: now) {
      GoalChartView(chart: chart, target: report.said(report.target), ink: DeskLook.ink, dim: DeskLook.dim, hairline: DeskLook.hairline, accent: DeskLook.accent, label: DeskText.style(12))
        .frame(height: 168)
        .padding(.top, 8)
    }
    if let outlook = report.outlook(now: now) { words(outlook).padding(.top, 9) }
    if !report.isManual { source.padding(.top, 8) }
  }

  private var days: some View {
    VStack(alignment: .leading, spacing: 6) {
      DeskGoalDays(days: report.activityDays, isLarge: true)
      HStack {
        Text((Calendar.current.date(byAdding: .day, value: 1 - report.activityDays.count, to: now) ?? now).formatted(.dateTime.day().month(.wide)))
        Spacer()
        Text("Today")
      }
      .look(DeskText.style(12)).foregroundStyle(DeskLook.dim)
      source.padding(.top, 2)
    }
    .padding(.top, 8)
  }

  private var source: some View {
    Text(verbatim: report.source(projects: appState.projects, routines: appState.routines)).look(DeskText.detail).foregroundStyle(DeskLook.dim).fixedSize(horizontal: false, vertical: true)
  }

  // MARK: Logging

  @ViewBuilder
  private var logging: some View {
    if report.kind == .area {
      HStack(spacing: 6) {
        DeskRingField(id: noteField, placeholder: "What did you do?", text: $note) { log(0) }
        Button("Log") { log(0) }.buttonStyle(DeskQuietStyle(look: .strong, height: 32, padding: 14))
      }
      .padding(.top, 14)
    } else if report.isManual {
      HStack(spacing: 6) {
        ForEach(report.logPresets.prefix(3), id: \.self) { preset in
          Button("+\(report.said(preset))") { log(preset) }.buttonStyle(DeskQuietStyle(look: .filled, height: 32)).fixedSize()
        }
        DeskRingField(id: amountField, placeholder: "Other", text: $amount) { log(typed) }.frame(width: 78)
        DeskRingField(id: noteField, placeholder: "Note", text: $note) { log(typed) }
        Button("Log") { log(typed) }.buttonStyle(DeskQuietStyle(look: .strong, height: 32, padding: 14))
      }
      .padding(.top, 14)
    } else if report.source == .focusTime {
      Button("Start a focus") { desk.sheet = .startFocus }.buttonStyle(DeskQuietStyle(look: .filled, height: 32)).padding(.top, 12)
    } else if report.source == .projectTasks, let project = appState.projects.first(where: { $0.id == goal.config.projectId }) {
      Button("Open \(project.name)") { appState.openProject(project) }.buttonStyle(DeskQuietStyle(look: .filled, height: 32)).padding(.top, 12)
    }
  }

  /// What is in "Other", or what the row's own button would log.
  private var typed: Double {
    let words = amount.trimmingCharacters(in: .whitespaces)
    return words.isEmpty ? report.quickAmount : Double(words.replacingOccurrences(of: ",", with: ".")) ?? 0
  }

  private func log(_ value: Double) {
    let words = note.trimmingCharacters(in: .whitespacesAndNewlines)
    guard report.kind == .area ? !words.isEmpty : value > 0 else { return desk.focus = report.kind == .area ? noteField : amountField }
    (amount, note) = ("", "")
    desk.focus = nil
    Task { await appState.deskCheckIn(report, amount: report.kind == .area ? 0 : value, note: words.isEmpty ? nil : words) }
  }

  private var checkIns: some View {
    VStack(spacing: 0) {
      ForEach(report.checkInsNewestFirst.prefix(5)) { checkIn in DeskGoalCheckIn(report: report, checkIn: checkIn) }
    }
    .padding(.top, 8)
  }

  // MARK: Changing it

  private var foot: some View {
    HStack(spacing: 6) {
      if goal.status != .completed, !report.needsSetup {
        if report.kind == .area {
          DeskChip(id: "\(goal.id)-quiet", text: "Tell me after \(report.quietThreshold) quiet days", isFilled: true) {
            DeskQuietDaysMenu(days: report.quietThreshold) { days in change { $0.quietDays = days } }
          }
        } else {
          aim
          when
        }
      }
      Spacer(minLength: 0)
      if report.kind == .target, isActive, !report.needsSetup {
        Button(report.isPaused ? "Resume" : "Pause this week") { Task { await appState.deskTurnPause(report) } }
        .buttonStyle(DeskQuietStyle())
      } else if goal.status == .completed {
        Button("Open again") { set(.active) }.buttonStyle(DeskQuietStyle())
      } else if goal.status == .paused {
        Button("Pick it up again") { set(.active) }.buttonStyle(DeskQuietStyle())
      } else if !report.needsSetup {
        Button("Finished") { set(.completed) }.buttonStyle(DeskQuietStyle())
      }
      DeskDots(id: "\(goal.id)-more", label: "More about \(goal.title)") { more }
      DeskIconButton(icon: .bin, label: "Delete \(goal.title)", size: 30, hint: "Delete") {
        desk.close()
        Task { await appState.deskDeleteGoal(goal.id) }
      }
    }
  }

  @ViewBuilder
  private var more: some View {
    DeskAct("Change what counts") { change(to: GoalForm(goal: goal)) }
    if isActive { DeskAct("Put on hold") { set(.paused) } }
    if goal.status == .paused, report.kind != .target { DeskAct("Finished") { set(.completed) } }
  }

  private var aim: some View {
    HStack(spacing: 5) {
      Text("Aim for").foregroundStyle(DeskLook.dim)
      // Its width follows what is typed.
      DeskField(id: targetField, text: $target, focus: $desk.focus, placeholder: "", style: DeskText.detail, lineHeight: 18, key: { key in
        guard key == .enter else { return false }
        desk.focus = nil
        return true
      })
      .frame(width: CGFloat(max(target.count, 2)) * 8 + 4)
      if !report.unit.isEmpty { Text(verbatim: report.unit).foregroundStyle(DeskLook.dim).fixedSize() }
    }
    .look(DeskText.detail)
    .lineLimit(1)
    .padding(.horizontal, 10)
    .frame(height: 28)
    .background(DeskLook.panel, in: RoundedRectangle(cornerRadius: 7, style: .continuous))
    .overlay(RoundedRectangle(cornerRadius: 7, style: .continuous).strokeBorder(desk.focus == targetField ? DeskLook.ink.opacity(0.34) : DeskLook.hairline, lineWidth: 1).allowsHitTesting(false))
    .contentShape(Rectangle())
    .onTapGesture { desk.focus = targetField }
  }

  @ViewBuilder
  private var when: some View {
    if report.kind == .target {
      DeskChip(id: "\(goal.id)-often", text: DeskWords.every(goal.config.timeframe), isFilled: true) {
        DeskOftenMenu(often: goal.config.timeframe) { often in change { $0.timeframe = often } }
      }
    } else if let due = goal.config.dueDate {
      DeskChip(id: "\(goal.id)-by", text: "By \(DeskWords.end(due))", isFilled: true) {
        DeskEndMenu(end: due) { day in change { $0.dueDate = day } }
      }
    }
  }

  private func change(_ change: @escaping (inout GoalDraft) -> Void) {
    desk.menu = nil
    Task { await appState.changeGoal(goal, "\(goal.title) changed", change) }
  }

  private func set(_ status: GoalStatus) { Task { await appState.deskSetGoal(goal, to: status) } }

  private func keepWhy() {
    let typed = why.trimmingCharacters(in: .whitespacesAndNewlines)
    guard typed != (goal.description ?? ""), appState.goals.contains(where: { $0.id == goal.id }) else { return }
    change { $0.why = typed }
  }

  private func keepTarget() {
    guard target != GoalReport.format(report.target), appState.goals.contains(where: { $0.id == goal.id }) else { return }
    guard let typed = Double(target.replacingOccurrences(of: ",", with: ".")), typed > 0 else { return target = GoalReport.format(report.target) }
    change { $0.target = typed }
  }
}

private struct DeskGoalCheckIn: View {
  let report: GoalReport
  let checkIn: GoalCheckIn
  @EnvironmentObject private var appState: AppState
  @State private var isOver = false

  var body: some View {
    HStack(spacing: 14) {
      if report.kind != .area { Text(verbatim: "+\(report.said(checkIn.amount))").monospacedDigit().foregroundStyle(DeskLook.ink).fixedSize().frame(minWidth: 64, alignment: .leading) }
      Text(verbatim: checkIn.note ?? (report.kind == .area ? "Logged" : "")).foregroundStyle(DeskLook.mid).lineLimit(2).frame(maxWidth: .infinity, alignment: .leading)
      Text(verbatim: DeskWords.logged(checkIn.date)).foregroundStyle(DeskLook.dim).fixedSize()
      DeskIconButton(icon: .close, label: "Remove \(report.kind == .area ? checkIn.note ?? "this" : report.said(checkIn.amount))", size: 24, iconSize: 12, hint: "Remove") {
        Task { await appState.undoable("Taken back", [.goal(report.id)]) { await appState.removeGoalCheckIn(goalID: report.id, checkInID: checkIn.id) } }
      }
#if os(macOS)
      // Not quite nothing, so that VoiceOver still finds it.
      .opacity(isOver ? 1 : 0.001)
#endif
    }
    .look(DeskText.nav)
    .frame(minHeight: 30)
    .contentShape(Rectangle())
    .deskHover($isOver)
  }
}

// MARK: - Making and changing

/// What a goal is, in one place for a new one and for one that changes.
private struct DeskGoalForm: View {
  @Binding var form: GoalForm
  let save: String
  /// Off where the row above already holds the name.
  var named = true
  let done: () -> Void
  let cancel: () -> Void
  @EnvironmentObject private var appState: AppState
  @EnvironmentObject private var desk: DeskModel

  private var projects: [ProjectEntity] { appState.projects.filter { !$0.archived || $0.id == form.draft.projectId } }
  private var routines: [RoutineEntity] { appState.routines.filter { !$0.archived || $0.id == form.draft.routineId } }

  var body: some View {
    let draft = form.draft
    VStack(alignment: .leading, spacing: 0) {
      if named {
        DeskField(id: .own("goal-name"), text: $form.draft.title, focus: $desk.focus, placeholder: draft.kind == .area ? "What do you want to keep alive?" : "What do you want to do?", style: DeskText.style(17, tracking: -0.01), lineHeight: 24, key: { key in
          guard key == .enter else { return false }
          if form.finished != nil { done() } else { desk.focus = draft.kind == .area ? .own("goal-tag") : .own("goal-target") }
          return true
        })
        .padding(.vertical, 5)
        .onChange(of: draft.title) { form.nameChanged(routines: routines) }
      } else {
        DeskSegments(choices: [("Finish", GoalKind.outcome), ("Again", .target), ("Keep alive", .area)], selected: draft.kind) { form.draft.kind = $0 }
      }
      SerenityFlowLayout(spacing: 6) { choices(draft) }.padding(.top, named ? 8 : 12)
      Text(verbatim: draft.previewSentence(projectName: projects.first { $0.id == draft.projectId }?.name, routineName: routines.first { $0.id == draft.routineId }?.title, targetText: form.targetText))
        .look(DeskText.body).lineSpacing(3).foregroundStyle(DeskLook.mid).fixedSize(horizontal: false, vertical: true)
        .padding(.top, 10)
      HStack(spacing: 4) {
        Button(save, action: done).buttonStyle(DeskQuietStyle(look: .strong, padding: 14)).disabled(form.finished == nil)
        Button("Cancel", action: cancel).buttonStyle(DeskQuietStyle(look: .faint, padding: 10))
      }
      .padding(.top, 14)
    }
    .onDisappear { desk.menu = nil }
  }

  @ViewBuilder
  private func choices(_ draft: GoalDraft) -> some View {
    if draft.kind == .area {
      DeskRingField(id: .own("goal-tag"), placeholder: "A tag that counts", text: $form.draft.areaTag).frame(width: 170)
      projectChip("Any project")
      DeskChip(id: "goal-quiet", text: "After \(draft.quietDays) quiet days") {
        DeskQuietDaysMenu(days: draft.quietDays) { days in pick { $0.draft.quietDays = days } }
      }
      .frame(height: 32)
    } else {
      DeskRingField(id: .own("goal-target"), placeholder: draft.source == .projectTasks && draft.kind == .outcome ? "All of them" : "How many", text: $form.targetText) { if form.finished != nil { done() } }.frame(width: 110)
      if draft.source == .manual {
        DeskRingField(id: .own("goal-unit"), placeholder: "Of what, like km", text: $form.draft.unit) { if form.finished != nil { done() } }.frame(width: 150)
      } else {
        Text(verbatim: draft.effectiveUnit).look(DeskText.body).foregroundStyle(DeskLook.dim).padding(.trailing, 8).frame(height: 32)
      }
      if draft.kind == .target {
        DeskChip(id: "goal-often", text: DeskWords.every(draft.timeframe)) { DeskOftenMenu(often: draft.timeframe) { often in pick { $0.draft.timeframe = often } } }.frame(height: 32)
      } else {
        DeskChip(id: "goal-by", text: "By \(DeskWords.end(draft.dueDate))") { DeskEndMenu(end: draft.dueDate) { day in pick { $0.draft.dueDate = day } } }.frame(height: 32)
      }
      DeskChip(id: "goal-source", text: GoalForm.title(draft.source), width: 232) {
        VStack(spacing: 0) {
          ForEach(GoalForm.sources, id: \.self) { source in
            DeskMenuRow(title: GoalForm.title(source), isChosen: source == draft.source) { pick { $0.choose(source, routines: routines) } }
          }
        }
      }
      .frame(height: 32)
      if draft.source == .projectTasks { projectChip("Which project?") }
      if draft.source == .routine {
        DeskChip(id: "goal-routine", text: routines.first { $0.id == draft.routineId }?.title ?? "Which routine?", isQuiet: draft.routineId == nil) {
          VStack(spacing: 0) {
            ForEach(routines) { routine in DeskMenuRow(title: routine.title, isChosen: routine.id == draft.routineId) { pick { $0.draft.routineId = routine.id } } }
          }
        }
        .frame(height: 32)
      }
    }
  }

  private func projectChip(_ none: String) -> some View {
    DeskChip(id: "goal-project", text: projects.first { $0.id == form.draft.projectId }?.name ?? none, isQuiet: form.draft.projectId == nil) {
      DeskProjectMenu(projects: projects, chosen: form.draft.projectId) { id in pick { $0.draft.projectId = id } }
    }
    .frame(height: 32)
  }

  private func pick(_ change: (inout GoalForm) -> Void) {
    desk.menu = nil
    change(&form)
  }
}

private struct DeskQuietDaysMenu: View {
  let days: Int
  let pick: (Int) -> Void

  var body: some View {
    VStack(spacing: 0) {
      ForEach(Array(Set([3, 5, 7, 10, 14, 30, days])).sorted(), id: \.self) { count in DeskMenuRow(title: "After \(count) quiet days", isChosen: count == days) { pick(count) } }
    }
  }
}

private struct DeskOftenMenu: View {
  let often: GoalTimeframe
  let pick: (GoalTimeframe) -> Void

  var body: some View {
    VStack(spacing: 0) {
      ForEach([GoalTimeframe.weekly, .monthly] + (often == .daily ? [.daily] : []), id: \.self) { choice in DeskMenuRow(title: DeskWords.every(choice), isChosen: choice == often) { pick(choice) } }
    }
  }
}

/// The ends of the next months, or any other day.
private struct DeskEndMenu: View {
  let end: Date
  let pick: (Date) -> Void
  @State private var picksDate = false
  @State private var date = Date()

  var body: some View {
    let calendar = Calendar.current
    VStack(spacing: 0) {
      if picksDate {
        DatePicker("By", selection: $date, displayedComponents: .date).datePickerStyle(.graphical).labelsHidden().tint(DeskLook.accent).padding(6)
        DeskMenuRow(title: "By \(DeskWords.end(date))") { pick(date) }
      } else {
        ForEach(DeskWords.monthEnds(from: Date()), id: \.self) { day in DeskMenuRow(title: "By \(DeskWords.end(day))", isChosen: calendar.isDate(day, inSameDayAs: end)) { pick(day) } }
        DeskMenuRow(title: "Another day") { picksDate = true }
      }
    }
    .onAppear { date = end }
  }
}

extension DeskWords {
  static func every(_ often: GoalTimeframe) -> String {
    switch often {
    case .daily: "Every day"
    case .weekly: "Every week"
    case .monthly: "Every month"
    }
  }

  /// "Yesterday", "19 December".
  static func logged(_ day: Date) -> String {
    let calendar = Calendar.current
    return calendar.isDateInToday(day) || calendar.isDateInYesterday(day) ? DeskClock.day(day) : end(day)
  }

  /// "31 March", with the year when it is another one.
  static func end(_ day: Date, now: Date = Date(), calendar: Calendar = .current) -> String {
    day.formatted(calendar.isDate(day, equalTo: now, toGranularity: .year) ? .dateTime.day().month(.wide) : .dateTime.day().month(.wide).year())
  }

  /// The last days of the next three months, of the half year after them, and of the year, a week away at least.
  static func monthEnds(from now: Date, calendar: Calendar = .current) -> [Date] {
    guard let month = calendar.dateInterval(of: .month, for: now)?.start else { return [] }
    let year = 12 - calendar.component(.month, from: now), soon = calendar.date(byAdding: .day, value: 7, to: now) ?? now
    return Array(Set([0, 1, 2, 3, 6, year < 2 ? year + 12 : year])).sorted().compactMap { calendar.date(byAdding: DateComponents(month: $0 + 1, day: -1), to: month) }.filter { $0 > soon }
  }
}

extension AppState {
  func deskCheckIn(_ report: GoalReport, amount: Double, note: String? = nil) async {
    await undoable(amount == 0 ? "Logged for \(report.goal.title)" : "Logged \(report.said(amount))", [.goal(report.id)]) { await checkInGoal(id: report.id, amount: amount, note: note) }
  }

  func deskTurnPause(_ report: GoalReport) async {
    let goal = report.goal
    await undoable(report.isPaused ? "\(goal.title) is on again" : "\(goal.title) is paused this week", [.goal(goal.id)]) {
      if report.isPaused { await resumeGoal(id: goal.id) } else { await pauseGoalForWeek(id: goal.id) }
    }
  }

  func deskSetGoal(_ goal: GoalEntity, to status: GoalStatus) async {
    let message = switch status {
    case .completed: "Finished: \(goal.title)"
    case .paused: "\(goal.title) is on hold"
    default: goal.status == .paused ? "\(goal.title) is on again" : "\(goal.title) is open again"
    }
    await undoable(message, [.goal(goal.id)]) { await setGoalStatus(id: goal.id, status: status) }
  }

  func deskDeleteGoal(_ id: String) async {
    guard let goal = goals.first(where: { $0.id == id }) else { return }
    await undoable("Deleted \(goal.title)", [.goal(id)]) { await deleteGoal(id: id) }
  }
}

extension DeskModel {
  func openGoal(_ id: String, in appState: AppState) { go(to: .goals, in: appState) { show(.goal(id)) } }
}
