#if os(iOS)
import SwiftUI

/// Goals: how each stands, and one opened in place to log, see its line, and change it.
struct PhoneGoalsPage: View {
  @EnvironmentObject private var appState: AppState
  @EnvironmentObject private var pages: PhonePages
  @EnvironmentObject private var sheets: PhoneSheets
  @Environment(\.accessibilityReduceMotion) private var reduceMotion
  @State private var openID: String?
  @State private var new: GoalForm?

  var body: some View {
    let reports = appState.goalReports(), pace = appState.goalsOnPace()
    ScrollViewReader { scroll in
      PhonePageBody(title: "Goals", figure: pace.all == 0 ? nil : ("\(pace.onPace)", "of \(pace.all) on pace")) {
        if reports.isEmpty { PhoneNothing("No goals yet. One that matters is enough.") }
        group(underWay(reports))
        let finished = reports.filter { $0.goal.status == .completed }
        if !finished.isEmpty {
          PhonePageHeading("Finished")
          group(finished)
        }
        PhonePageHeading("Add a goal")
        adding(scroll)
      }
      .refreshable { await appState.refreshCoreWorkflowData() }
      .task(id: appState.focusedGoalID) { await reveal(scroll) }
      .onChange(of: appState.goals.count) { Task { await reveal(scroll) } }
    }
  }

  /// Those with a pace first, then what only wants to be kept alive, then what waits.
  private func underWay(_ reports: [GoalReport]) -> [GoalReport] {
    func place(_ report: GoalReport) -> Int { report.goal.status == .paused ? 3 : report.needsSetup ? 2 : report.kind == .area ? 1 : 0 }
    return (0...3).flatMap { n in reports.filter { $0.goal.status != .completed && place($0) == n } }
  }

  private func group(_ reports: [GoalReport]) -> some View {
    ForEach(Array(reports.enumerated()), id: \.element.id) { i, report in
      PhoneGoalRow(report: report, isOpen: openID == report.id, isLast: i == reports.count - 1) {
        withAnimation(SerenityLook.Motion.calm(SerenityLook.Motion.row, reduceMotion)) { openID = openID == report.id ? nil : report.id }
      }
      .id(report.id)
    }
  }

  /// Opens the goal that Today, a link or search asked for, once the goals are there.
  private func reveal(_ scroll: ScrollViewProxy) async {
    guard let id = appState.focusedGoalID, appState.goals.contains(where: { $0.id == id }) else { return }
    openID = id
    // The page is still sliding in, and the row has to have its height.
    try? await Task.sleep(for: .milliseconds(350))
    withAnimation(SerenityLook.Motion.calm(SerenityLook.Motion.row, reduceMotion)) { scroll.scrollTo(id, anchor: .top) }
    appState.focusedGoalID = nil
  }

  // MARK: A new one

  @ViewBuilder
  private func adding(_ scroll: ScrollViewProxy) -> some View {
    if let form = new {
      VStack(alignment: .leading, spacing: 10) {
        PhoneGoalFields(form: Binding(get: { new ?? form }, set: { new = $0 }), isNew: true)
        HStack(spacing: 4) {
          Button("Add goal") {
            new = nil
            Task { await appState.save(form) }
          }
          .buttonStyle(PhoneLightStyle())
          .disabled(form.finished == nil)
          Button("Cancel") { withAnimation(SerenityLook.Motion.calm(SerenityLook.Motion.row, reduceMotion)) { new = nil } }.buttonStyle(PhoneQuietStyle())
        }
      }
      .padding(EdgeInsets(top: 14, leading: 18, bottom: 12, trailing: 18))
      .modifier(PhoneOpenCard(isOpen: true))
      .padding(.horizontal, -8)
      .id("new")
      .transition(.opacity)
    } else {
      VStack(spacing: 8) {
        ForEach([GoalKind.outcome, .target, .area], id: \.self) { kind in
          Button {
            withAnimation(SerenityLook.Motion.calm(SerenityLook.Motion.row, reduceMotion)) {
              new = GoalForm(kind: kind)
            }
            Task {
              // Once the keyboard has taken its room.
              try? await Task.sleep(for: .milliseconds(450))
              withAnimation(SerenityLook.Motion.calm(SerenityLook.Motion.row, reduceMotion)) { scroll.scrollTo("new", anchor: .bottom) }
            }
          } label: {
            VStack(alignment: .leading, spacing: 1) {
              Text(GoalForm.title(kind)).look(PhoneText.row).foregroundStyle(PhoneLook.ink)
              Text(GoalForm.example(kind)).look(PhoneText.note).foregroundStyle(PhoneLook.dim)
            }
            .multilineTextAlignment(.leading)
            .padding(.horizontal, 18)
            .padding(.vertical, 14)
            .frame(maxWidth: .infinity, alignment: .leading)
            .modifier(PhoneOpenCard(isOpen: true))
            .contentShape(Rectangle())
          }
          .buttonStyle(.plain)
          .accessibilityElement(children: .combine)
          .accessibilityAddTraits(.isButton)
        }
      }
      .padding(.horizontal, -8)
      .padding(.top, 2)
    }
  }
}

// MARK: - One goal

private struct PhoneGoalRow: View {
  @EnvironmentObject private var appState: AppState
  let report: GoalReport
  let isOpen: Bool
  let isLast: Bool
  let toggle: () -> Void
  @Environment(\.dynamicTypeSize) private var typeSize

  private var isFinished: Bool { report.goal.status == .completed }
  private var logs: Bool { report.isManual && report.goal.status == .active && !report.isPaused && !report.needsSetup }

  var body: some View {
    let line = typeSize.isAccessibilitySize ? AnyLayout(VStackLayout(alignment: .leading, spacing: 6)) : AnyLayout(HStackLayout(spacing: 14))
    VStack(alignment: .leading, spacing: 0) {
      line {
        Button(action: toggle) {
          VStack(alignment: .leading, spacing: 1) {
            Text(report.goal.title).look(PhoneText.row).foregroundStyle(PhoneLook.ink)
            Text(report.standing).look(PhoneText.detail).foregroundStyle(report.isQuiet && report.goal.status == .active ? PhoneLook.late : PhoneLook.dim)
          }
          .multilineTextAlignment(.leading)
          .fixedSize(horizontal: false, vertical: true)
          .frame(maxWidth: .infinity, minHeight: 44, alignment: .leading)
          .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityElement(children: .combine)
        .accessibilityHint(isOpen ? "Closes" : "Opens")
        .accessibilityAddTraits(isOpen ? [.isButton, .isSelected] : .isButton)
        HStack(spacing: 14) {
          if report.kind != .area, !isFinished, !report.needsSetup { PhoneGoalFigure(report: report, showsUnit: false) }
          if logs {
            Button("+\(GoalReport.number(report.quickAmount))") { Task { await appState.phoneQuickLog(report, amount: report.quickAmount) } }
              .buttonStyle(PhoneGoStyle())
              .accessibilityLabel("Log \(report.said(report.quickAmount)) for \(report.goal.title)")
          }
        }
        .fixedSize()
      }
      if isOpen {
        PhoneGoalDetail(report: report).transition(.opacity.combined(with: .offset(y: -8)))
      } else if !isFinished {
        Group {
          if report.kind == .area {
            PhoneDayStrip(days: report.activityDays)
          } else if !report.needsSetup {
            PhoneGoalBar(fraction: report.fraction, expected: report.isPaused ? nil : report.expectedFraction)
          }
        }
        .padding(.top, 9)
      }
    }
    .padding(EdgeInsets(top: 13, leading: isOpen ? 14 : 0, bottom: isOpen ? 10 : 17, trailing: isOpen ? 14 : 0))
    .modifier(PhoneOpenCard(isOpen: isOpen))
    .overlay(alignment: .bottom) { if !isOpen, !isLast { PhoneLook.hairline.frame(height: 1) } }
    .padding(.horizontal, isOpen ? -14 : 0)
    .padding(.vertical, isOpen ? 8 : 0)
  }
}

/// Four weeks, a square a day, today last.
struct PhoneDayStrip: View {
  let days: [Int]
  var height: CGFloat = 16

  var body: some View {
    HStack(spacing: height > 20 ? 3 : 2) {
      ForEach(Array(days.enumerated()), id: \.offset) { i, count in
        RoundedRectangle(cornerRadius: height > 20 ? 4 : 2, style: .circular)
          .fill(count == 0 ? PhoneLook.ink.opacity(0.11) : i == days.count - 1 ? PhoneLook.sun : PhoneLook.ink.opacity(count > 1 ? 0.85 : 0.58))
          .frame(height: height)
      }
    }
    .accessibilityElement()
    .accessibilityLabel("Something on \(days.filter { $0 > 0 }.count) of the last \(days.count) days")
  }
}

private struct PhoneGoalDetail: View {
  @EnvironmentObject private var appState: AppState
  @EnvironmentObject private var pages: PhonePages
  @EnvironmentObject private var sheets: PhoneSheets
  let report: GoalReport
  @State private var amount = ""
  @State private var note = ""
  @State private var why: String
  @State private var target: String
  @State private var misses: CGFloat = 0
  @FocusState private var focus: Field?

  private enum Field { case amount, note, why, target }

  init(report: GoalReport) {
    self.report = report
    _why = State(initialValue: report.goal.description ?? "")
    _target = State(initialValue: GoalReport.format(report.target))
  }

  private var goal: GoalEntity { report.goal }
  private var isActive: Bool { goal.status == .active }

  var body: some View {
    VStack(alignment: .leading, spacing: 0) {
      if report.needsSetup {
        words("Pick what moves it: amounts you log, a routine you keep, or tasks in a project.")
        Button("Choose what counts") { sheets.open(.goal(GoalForm(goal: goal))) }.buttonStyle(PhoneLightStyle()).padding(.top, 10)
      } else if goal.status != .completed {
        if report.kind == .area { days } else { line }
        if isActive, !report.isPaused { logging }
      }
      checkIns
      PhoneField(prompt: "Why it matters", text: $why, ink: PhoneLook.ink.opacity(0.74), lines: 1...6)
        .focused($focus, equals: .why)
        .padding(.vertical, 8)
        .padding(.top, 4)
      foot
    }
    .onChange(of: focus) { was, _ in
      if was == .why { keepWhy() }
      if was == .target { keepTarget() }
    }
    .onDisappear {
      keepWhy()
      keepTarget()
    }
    .onChange(of: goal.description) { why = goal.description ?? "" }
    .onChange(of: report.target) { target = GoalReport.format(report.target) }
  }

  private func words(_ text: String) -> some View {
    Text(text).look(SerenityLook.TextStyle(size: 16, scalesWith: .callout)).lineSpacing(3).foregroundStyle(PhoneLook.ink.opacity(0.74)).fixedSize(horizontal: false, vertical: true).padding(.top, 10)
  }

  // MARK: How it goes

  @ViewBuilder
  private var line: some View {
    if let chart = GoalChart(report) {
      GoalChartView(chart: chart, target: report.said(report.target), ink: PhoneLook.ink, dim: PhoneLook.dim, hairline: PhoneLook.hairline, accent: PhoneLook.sun)
        .frame(height: 170)
        .padding(.top, 10)
    }
    if let outlook = report.outlook() { words(outlook) }
    if !report.isManual { Text(source).look(PhoneText.note).foregroundStyle(PhoneLook.dim).fixedSize(horizontal: false, vertical: true).padding(.top, 8) }
  }

  private var days: some View {
    VStack(alignment: .leading, spacing: 6) {
      PhoneDayStrip(days: report.activityDays, height: 44)
      HStack {
        Text((Calendar.current.date(byAdding: .day, value: 1 - report.activityDays.count, to: Date()) ?? Date()).formatted(.dateTime.day().month(.wide)))
        Spacer()
        Text("Today")
      }
      .look(SerenityLook.TextStyle(size: 13, scalesWith: .footnote))
      .foregroundStyle(PhoneLook.dim)
      Text(source).look(PhoneText.note).foregroundStyle(PhoneLook.dim).fixedSize(horizontal: false, vertical: true).padding(.top, 2)
    }
    .padding(.top, 14)
  }

  private var source: String { report.source(projects: appState.projects, routines: appState.routines) }

  // MARK: Logging

  @ViewBuilder
  private var logging: some View {
    if report.kind == .area {
      HStack(spacing: 8) {
        PhoneRingField(prompt: "What did you do?", text: $note).focused($focus, equals: .note).submitLabel(.done).onSubmit { log(0) }
        Button("Log") { log(0) }.buttonStyle(PhoneLightStyle())
      }
      .modifier(PhoneShake(times: misses))
      .padding(.top, 12)
    } else if report.isManual {
      VStack(spacing: 6) {
        PhoneBeside {
          SerenityFlowLayout(spacing: 8) {
            ForEach(report.logPresets.prefix(3), id: \.self) { preset in
              Button("+\(report.said(preset))") { log(preset) }.buttonStyle(PhoneChoiceStyle(isOn: false))
            }
          }
          .layoutPriority(1)
          PhoneRingField(prompt: "Other", text: $amount).focused($focus, equals: .amount).keyboardType(.decimalPad).frame(minWidth: 84)
        }
        HStack(spacing: 8) {
          PhoneRingField(prompt: "Note", text: $note).focused($focus, equals: .note).submitLabel(.done).onSubmit { log(typed) }
          Button("Log") { log(typed) }.buttonStyle(PhoneLightStyle())
        }
        .modifier(PhoneShake(times: misses))
      }
      .padding(.top, 14)
    } else if report.source == .focusTime {
      Button("Start a focus") { sheets.open(.focus(.starting(appState))) }.buttonStyle(PhoneLightStyle()).padding(.top, 10)
    } else if report.source == .projectTasks, let project = goal.config.projectId {
      Button("Open the project") {
        pages.closeAll()
        pages.plan = PhonePlanRequest(face: .projects, project: project)
        appState.setSection(.actionHub)
      }
      .buttonStyle(PhoneLightStyle())
      .padding(.top, 10)
    }
  }

  /// What is in "Other", or what the first button would log.
  private var typed: Double {
    if amount.trimmingCharacters(in: .whitespaces).isEmpty { return report.quickAmount }
    return Double(amount.replacingOccurrences(of: ",", with: ".")) ?? 0
  }

  private func log(_ value: Double) {
    let words = note.trimmingCharacters(in: .whitespacesAndNewlines)
    guard report.kind == .area ? !words.isEmpty : value > 0 else {
      focus = report.kind == .area ? .note : .amount
      PhoneHaptics.warning()
      return withAnimation(.linear(duration: 0.4)) { misses += 1 }
    }
    (amount, note, focus) = ("", "", nil)
    Task { await appState.phoneQuickLog(report, amount: report.kind == .area ? 0 : value, note: words.isEmpty ? nil : words) }
  }

  private var checkIns: some View {
    VStack(spacing: 0) {
      ForEach(report.checkInsNewestFirst.prefix(5)) { checkIn in
        HStack(spacing: 14) {
          if report.kind != .area { Text("+\(report.said(checkIn.amount))").look(PhoneText.button).monospacedDigit().foregroundStyle(PhoneLook.ink).lineLimit(1).fixedSize().frame(minWidth: 58, alignment: .leading) }
          Text(checkIn.note ?? (report.kind == .area ? "Logged" : "")).foregroundStyle(PhoneLook.ink.opacity(0.74)).lineLimit(2).frame(maxWidth: .infinity, alignment: .leading)
          Text(PhoneClock.day(checkIn.date)).foregroundStyle(PhoneLook.dim).lineLimit(1).fixedSize()
          PhoneIconButton(icon: .close, label: "Remove \(report.kind == .area ? checkIn.note ?? "this" : report.said(checkIn.amount))", size: 15) {
            Task { await appState.undoable("Taken back", [.goal(goal.id)]) { await appState.removeGoalCheckIn(goalID: goal.id, checkInID: checkIn.id) } }
          }
          .padding(.horizontal, -8)
        }
        .look(PhoneText.note)
        .frame(minHeight: 40)
      }
    }
    .padding(.top, 8)
  }

  // MARK: Changing it

  private var foot: some View {
    VStack(alignment: .leading, spacing: 0) {
      if goal.status != .completed, !report.needsSetup {
        SerenityFlowLayout(spacing: 8) {
          if report.kind == .area {
            PhonePick(name: "Tell me after", choices: Array(Set([3, 5, 7, 10, 14, 30, report.quietThreshold])).sorted().map { ("Tell me after \($0) quiet days", $0) }, selected: report.quietThreshold) { days in change { $0.quietDays = days } }
          } else {
            aim
            when
          }
        }
        .padding(.top, 6)
      }
      SerenityFlowLayout(spacing: 0) {
        if report.kind == .target, isActive, !report.needsSetup {
          Button(report.isPaused ? "Resume" : "Pause this week") {
            Task {
              await appState.undoable(report.isPaused ? "\(goal.title) is on again" : "\(goal.title) is paused this week", [.goal(goal.id)]) {
                if report.isPaused { await appState.resumeGoal(id: goal.id) } else { await appState.pauseGoalForWeek(id: goal.id) }
              }
            }
          }
        }
        if report.kind != .target, goal.status != .paused { Button(goal.status == .completed ? "Open again" : "Finished") { set(goal.status == .completed ? .active : .completed) } }
        Button("Change") { sheets.open(.goal(GoalForm(goal: goal))) }
        if goal.status != .completed { Button(goal.status == .paused ? "Pick it up again" : "Put on hold") { set(goal.status == .paused ? .active : .paused) } }
        PhoneIconButton(icon: .bin, label: "Delete \(goal.title)") { Task { await appState.undoable("Deleted \(goal.title)", [.goal(goal.id)]) { await appState.deleteGoal(id: goal.id) } } }
      }
      .buttonStyle(PhoneQuietStyle())
      .padding(.horizontal, -12)
    }
  }

  private var aim: some View {
    HStack(spacing: 6) {
      Text("Aim for").foregroundStyle(PhoneLook.dim)
      TextField("", text: $target).focused($focus, equals: .target).keyboardType(.decimalPad).multilineTextAlignment(.trailing).foregroundStyle(PhoneLook.ink).tint(PhoneLook.sun).fixedSize().frame(minWidth: 30)
        .accessibilityLabel("Aim for")
      if !report.unit.isEmpty { Text(report.unit).foregroundStyle(PhoneLook.dim) }
    }
    .look(PhoneText.note)
    .lineLimit(1)
    .padding(.horizontal, 14)
    .frame(minHeight: 38)
    .overlay(Capsule().strokeBorder(PhoneLook.hairline, lineWidth: 1))
    .contentShape(Capsule())
    .onTapGesture { focus = .target }
    .padding(.vertical, 3)
  }

  @ViewBuilder
  private var when: some View {
    if report.kind == .target {
      PhonePick(name: "How often", choices: [("Every week", GoalTimeframe.weekly), ("Every month", .monthly)] + (goal.config.timeframe == .daily ? [("Every day", .daily)] : []), selected: goal.config.timeframe) { often in change { $0.timeframe = often } }
    } else if let due = goal.config.dueDate {
      PhoneDatePill(date: due) { day in change { $0.dueDate = day } }
    }
  }

  private func change(_ change: @escaping (inout GoalDraft) -> Void) { Task { await appState.changeGoal(goal, "\(goal.title) changed", change) } }

  private func set(_ status: GoalStatus) {
    let message = switch status {
    case .completed: "Finished: \(goal.title)"
    case .paused: "\(goal.title) is on hold"
    default: goal.status == .paused ? "\(goal.title) is on again" : "\(goal.title) is open again"
    }
    Task { await appState.undoable(message, [.goal(goal.id)]) { await appState.setGoalStatus(id: goal.id, status: status) } }
  }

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

/// "By 31 December", which opens a calendar.
struct PhoneDatePill: View {
  let date: Date
  let choose: (Date) -> Void
  @State private var picks = false

  var body: some View {
    Button { picks = true } label: { PhonePill("By \(date.formatted(.dateTime.day().month(.wide)))") }
      .buttonStyle(.plain)
      .popover(isPresented: $picks) {
        DatePicker("By", selection: Binding(get: { date }, set: {
          choose($0)
          picks = false
        }), displayedComponents: .date)
        .datePickerStyle(.graphical)
        .tint(PhoneLook.sun)
        .padding(12)
        .frame(width: 330)
        .presentationCompactAdaptation(.popover)
      }
  }
}

// MARK: - Making and changing

struct PhoneGoalFields: View {
  @EnvironmentObject private var appState: AppState
  @Binding var form: GoalForm
  let isNew: Bool
  @FocusState private var isNaming: Bool

  private var projects: [ProjectEntity] { appState.projects.filter { !$0.archived || $0.id == form.draft.projectId } }
  private var routines: [RoutineEntity] { appState.routines.filter { !$0.archived || $0.id == form.draft.routineId } }

  var body: some View {
    let draft = form.draft
    VStack(alignment: .leading, spacing: 8) {
      PhoneField(prompt: draft.kind == .area ? "What do you want to keep alive?" : "What do you want to do?", text: $form.draft.title, style: SerenityLook.TextStyle(size: 20, weight: .medium, tracking: -0.02, scalesWith: .title3), lines: 1...3)
        .focused($isNaming)
        .frame(minHeight: 44)
        .onChange(of: draft.title) { form.nameChanged(routines: routines) }
      if draft.kind == .area {
        HStack(spacing: 8) {
          PhoneRingField(prompt: "A tag that counts", text: $form.draft.areaTag).textInputAutocapitalization(.never).autocorrectionDisabled()
          projectPick("Any project")
        }
        PhonePick(name: "Tell me after", choices: Array(Set([3, 5, 7, 10, 14, 30, draft.quietDays])).sorted().map { ("After \($0) quiet days", $0) }, selected: draft.quietDays) { form.draft.quietDays = $0 }
      } else {
        HStack(spacing: 8) {
          PhoneRingField(prompt: draft.source == .projectTasks && draft.kind == .outcome ? "All of them" : "How many", text: $form.targetText).keyboardType(.decimalPad)
          if draft.source == .manual {
            PhoneRingField(prompt: "Of what, like km", text: $form.draft.unit).textInputAutocapitalization(.never).autocorrectionDisabled()
          } else {
            Text(draft.effectiveUnit).look(PhoneText.note).foregroundStyle(PhoneLook.dim).frame(maxWidth: .infinity, alignment: .leading)
          }
        }
        SerenityFlowLayout(spacing: 8) {
          if draft.kind == .target {
            PhonePick(name: "How often", choices: [("Every week", GoalTimeframe.weekly), ("Every month", .monthly)], selected: draft.timeframe) { form.draft.timeframe = $0 }
          } else {
            PhoneDatePill(date: draft.dueDate) { form.draft.dueDate = $0 }
          }
          PhonePick(name: "What counts", choices: GoalForm.sources.map { (GoalForm.title($0), $0) }, selected: draft.source) { form.choose($0, routines: routines) }
          if draft.source == .projectTasks { projectPick("Which project?") }
          if draft.source == .routine {
            PhonePick(name: "Which routine?", choices: [("Which routine?", nil)] + routines.map { ($0.title, Optional($0.id)) }, selected: draft.routineId) { form.draft.routineId = $0 }
          }
        }
      }
      Text(draft.previewSentence(
        projectName: projects.first { $0.id == draft.projectId }?.name,
        routineName: routines.first { $0.id == draft.routineId }?.title,
        targetText: form.targetText
      ))
      .look(SerenityLook.TextStyle(size: 16, scalesWith: .callout))
      .foregroundStyle(PhoneLook.ink.opacity(0.74))
      .fixedSize(horizontal: false, vertical: true)
      .padding(.top, 2)
    }
    .onAppear { if isNew { isNaming = true } }
  }

  private func projectPick(_ none: String) -> some View {
    PhonePick(name: none, choices: [(none, nil)] + projects.map { ($0.name, Optional($0.id)) }, selected: form.draft.projectId) { form.draft.projectId = $0 }
  }
}

/// Everything about a goal, for what cannot be changed in its row.
struct PhoneGoalSheet: View {
  @EnvironmentObject private var appState: AppState
  @EnvironmentObject private var sheets: PhoneSheets
  @State private var form: GoalForm
  private let was: GoalForm

  init(form: GoalForm) {
    was = form
    _form = State(initialValue: form)
  }

  var body: some View {
    PhoneSheetFrame {
      VStack(alignment: .leading, spacing: 10) {
        PhoneSegments(choices: [("Finish", GoalKind.outcome), ("Again", .target), ("Keep alive", .area)], selected: form.draft.kind) { form.draft.kind = $0 }
        Text(GoalForm.example(form.draft.kind)).look(PhoneText.note).foregroundStyle(PhoneLook.dim)
        PhoneGoalFields(form: $form, isNew: false)
        PhoneFormTitle("Why it matters")
        PhoneField(prompt: "Yours to write, or leave empty", text: $form.draft.why, lines: 1...5)
      }
    } foot: {
      Button("Cancel") { sheets.leave(appState) }.buttonStyle(PhoneGoStyle(quiet: true, wide: true))
      Button("Save") {
        let form = form
        sheets.close()
        Task { await appState.save(form) }
      }
      .buttonStyle(PhoneSaveStyle())
      .disabled(form.finished == nil)
    }
    .onAppear { remember() }
    .onChange(of: form) { remember() }
  }

  private func remember() {
    let (was, form) = (was, form)
    sheets.unsaved = { form == was ? nil : .goal(form) }
  }
}
#endif
