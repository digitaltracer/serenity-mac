#if os(iOS)
import SwiftUI

/// The week behind: what happened, what is still open, the goals, and three things for the next one.
struct PhoneReviewPage: View {
  @EnvironmentObject private var appState: AppState
  @EnvironmentObject private var pages: PhonePages
  @Environment(\.accessibilityReduceMotion) private var reduceMotion
  @State private var step = ReviewPage.Step.happened
  @State private var direction: CGFloat = 1
  @State private var openWeek: String?

  var body: some View {
    let page = appState.reviewPage()
    PhonePageBody(title: "Review", figure: (ReviewPage.hours(page.recap.focus.hours), "h of focus")) {
      Text(page.range).look(PhoneText.body).foregroundStyle(PhoneLook.dim).padding(.top, -8).padding(.bottom, 14)
      PhoneTiles(tiles: ReviewPage.Step.allCases.map { step in
        let number = page.number(step)
        return PhoneTile(id: step.rawValue, number: number.number, unit: number.unit, name: name(step))
      }, selected: step.rawValue) { id in
        guard let next = ReviewPage.Step(rawValue: id) else { return }
        let all = ReviewPage.Step.allCases
        direction = (all.firstIndex(of: next) ?? 0) > (all.firstIndex(of: step) ?? 0) ? 1 : -1
        withAnimation(SerenityLook.Motion.calm(SerenityLook.Motion.swapIn, reduceMotion)) { step = next }
      }
      .padding(.horizontal, -6)
      .padding(.bottom, 18)
      PhoneFaces(face: step, direction: direction) {
        switch step {
        case .happened: PhoneReviewHappened(page: page, before: appState.lastReviewLine(before: page))
        case .open: PhoneReviewOpen(page: page)
        case .goals: PhoneReviewGoals(page: page)
        case .next: PhoneReviewNext(page: page)
        }
      }
      if step == .next || step == .happened { earlier(page) }
    }
    .task(id: page.recap.weekStart) { await appState.prepareWeeklyReview(weekStart: page.recap.weekStart) }
  }

  private func name(_ step: ReviewPage.Step) -> String {
    switch step {
    case .happened: "Happened"
    case .open: "Open"
    case .goals: "Goals"
    case .next: "Next"
    }
  }

  @ViewBuilder
  private func earlier(_ page: ReviewPage) -> some View {
    let old = appState.weeklyReviews.filter { $0.completedAt != nil && $0.weekKey != page.review?.weekKey }.sorted { $0.weekStart > $1.weekStart }
    if !old.isEmpty {
      PhonePageHeading("Earlier weeks")
      ForEach(old) { review in
        PhoneOlderRow(title: ReviewPage.range(review.weekStart), preview: ReviewPage.summary(review), isOpen: openWeek == review.id, isFirst: review.id == old.first?.id) {
          withAnimation(SerenityLook.Motion.calm(SerenityLook.Motion.row, reduceMotion)) { openWeek = openWeek == review.id ? nil : review.id }
        } content: { PhoneOldWeek(review: review) }
      }
    }
  }
}

private struct PhoneOldWeek: View {
  let review: WeeklyReviewEntity

  var body: some View {
    let payload = review.payload
    VStack(alignment: .leading, spacing: 12) {
      part(nil, [ReviewPage.summary(review)] + payload.snapshot.routineLines)
      part("Goals", payload.snapshot.goals.map { "\($0.title): \($0.status.prefix(1).lowercased() + $0.status.dropFirst())" })
      part("What stood out", payload.findings.map(\.title))
      part("Picked for the week after", payload.picks.map(\.title))
      part("Changed", payload.actions.map { action in "\(action.title)\(action.undoneAt != nil ? ", taken back" : "")\(action.outcomeText.map { ". \($0)" } ?? "")" })
      if !payload.why.isEmpty { part("In your words", [payload.why]) }
    }
    .padding(.bottom, 6)
  }

  @ViewBuilder
  private func part(_ title: String?, _ lines: [String]) -> some View {
    if !lines.isEmpty {
      VStack(alignment: .leading, spacing: 3) {
        if let title { Text(title).look(PhoneText.detail).foregroundStyle(PhoneLook.dim) }
        ForEach(Array(lines.enumerated()), id: \.offset) { Text($0.element).look(SerenityLook.TextStyle(size: 16, scalesWith: .callout)).foregroundStyle(PhoneLook.ink.opacity(0.74)).fixedSize(horizontal: false, vertical: true) }
      }
    }
  }
}

// MARK: - What happened

private struct PhoneReviewHappened: View {
  @EnvironmentObject private var appState: AppState
  @Environment(\.accessibilityReduceMotion) private var reduceMotion
  let page: ReviewPage
  let before: String?
  @State private var day: Date?
  @State private var openFinding: String?
  @State private var showsSources = false

  var body: some View {
    VStack(alignment: .leading, spacing: 0) {
      PhoneWeekChart(bars: page.bars, selected: day) { tapped in
        withAnimation(SerenityLook.Motion.calm(SerenityLook.Motion.row, reduceMotion)) { day = day == tapped ? nil : tapped }
      }
      HStack(spacing: 16) {
        key(PhoneLook.ink.opacity(0.78), "Focus, \(ReviewPage.hours(page.recap.focus.hours)) h")
        key(PhoneLook.ink.opacity(0.26), "Meetings, \(ReviewPage.hours(page.bars.reduce(0) { $0 + $1.meetings })) h")
      }
      .padding(.top, 12)
      if let day, let shown = page.recap.days.first(where: { $0.date == day }) { inside(shown) } else { week }
    }
  }

  private func key(_ colour: Color, _ text: String) -> some View {
    HStack(spacing: 8) {
      RoundedRectangle(cornerRadius: 3).fill(colour).frame(width: 9, height: 9)
      Text(text).look(PhoneText.detail).foregroundStyle(PhoneLook.dim)
    }
  }

  @ViewBuilder
  private func inside(_ day: WeeklyRecap.Day) -> some View {
    let lines = page.lines(day)
    PhonePageHeading(day.date.formatted(.dateTime.weekday(.wide).day().month(.wide)))
    if lines.isEmpty { Text("A day off. Nothing finished, nothing missed.").look(PhoneText.body).foregroundStyle(PhoneLook.dim).padding(.vertical, 8) }
    ForEach(lines) { line in
      HStack(alignment: .firstTextBaseline, spacing: 13) {
        Group {
          switch line.kind {
          case .done: SerenityIconView(.tick, size: 16)
          case .focus: SerenityIconView(.focus, size: 16)
          case .meeting: SerenityIconView(.plan, size: 16)
          case .journal: SerenityIconView(.phoneJournal, size: 16)
          }
        }
        .foregroundStyle(PhoneLook.dim)
        .alignmentGuide(.firstTextBaseline) { $0[.bottom] - 3 }
        .accessibilityHidden(true)
        Text(line.title).look(PhoneText.body).foregroundStyle(PhoneLook.ink).fixedSize(horizontal: false, vertical: true).frame(maxWidth: .infinity, alignment: .leading)
        if !line.note.isEmpty { Text(line.note).look(PhoneText.detail).foregroundStyle(PhoneLook.dim).lineLimit(1).fixedSize() }
      }
      .padding(.vertical, 8)
      .frame(minHeight: 46)
      .accessibilityElement(children: .combine)
    }
  }

  @ViewBuilder
  private var week: some View {
    if let before { Text(before).look(PhoneText.note).foregroundStyle(PhoneLook.dim).fixedSize(horizontal: false, vertical: true).padding(.top, 18) }
    PhonePageHeading("What stands out")
    if page.findings.isEmpty {
      Text(page.recap.hasPatterns ? "Nothing out of the ordinary." : "What repeats shows up after four weeks.").look(PhoneText.body).foregroundStyle(PhoneLook.dim).padding(.vertical, 8)
    }
    ForEach(page.findings) { finding in
      PhoneFindingRow(finding: finding, page: page, isOpen: openFinding == finding.id) {
        withAnimation(SerenityLook.Motion.calm(SerenityLook.Motion.row, reduceMotion)) { openFinding = openFinding == finding.id ? nil : finding.id }
      }
    }
    ForEach(page.hidden) { finding in
      HStack {
        Text("Hidden: \(finding.title)").look(PhoneText.note).foregroundStyle(PhoneLook.dim).lineLimit(2).frame(maxWidth: .infinity, alignment: .leading)
        Button("Undo") { if let key = page.review?.weekKey { Task { await appState.undoNotUseful(finding.id, weekKey: key) } } }.buttonStyle(PhoneQuietStyle(isStrong: true)).padding(.trailing, -12)
      }
    }
    PhonePageHeading("In numbers")
    ForEach(Array(page.measures.enumerated()), id: \.element.id) { i, measure in
      HStack(spacing: 12) {
        VStack(alignment: .leading, spacing: 1) {
          Text(measure.title).look(PhoneText.body).foregroundStyle(PhoneLook.ink)
          if !measure.note.isEmpty { Text(measure.note).look(PhoneText.detail).foregroundStyle(PhoneLook.dim) }
        }
        .fixedSize(horizontal: false, vertical: true)
        .frame(maxWidth: .infinity, alignment: .leading)
        Text(measure.value).look(SerenityLook.TextStyle(size: 23, weight: .light, tracking: -0.03, scalesWith: .title2, growth: 1.6)).monospacedDigit().foregroundStyle(PhoneLook.ink).lineLimit(1).fixedSize()
      }
      .padding(.vertical, 9)
      .frame(minHeight: 58)
      .overlay(alignment: .top) { if i > 0 { PhoneLook.hairline.frame(height: 1) } }
      .accessibilityElement(children: .combine)
    }
    sources
  }

  @ViewBuilder
  private var sources: some View {
    Button { withAnimation(SerenityLook.Motion.calm(SerenityLook.Motion.row, reduceMotion)) { showsSources.toggle() } } label: {
      HStack(spacing: 4) {
        Text(page.sources).look(PhoneText.note).multilineTextAlignment(.leading).fixedSize(horizontal: false, vertical: true)
        SerenityIconView(.down, size: 16).rotationEffect(.degrees(showsSources ? 180 : 0))
      }
      .foregroundStyle(PhoneLook.dim)
      .frame(minHeight: 44)
      .contentShape(Rectangle())
    }
    .buttonStyle(.plain)
    .padding(.top, 10)
    .accessibilityHint(showsSources ? "Closes" : "Shows all of them")
    if showsSources {
      ForEach(WeeklyRecap.SourceItem.Kind.allCases, id: \.self) { kind in
        let items = page.recap.sourceItems.filter { $0.kind == kind }
        if !items.isEmpty {
          Text(kind.title).look(PhoneText.detail).foregroundStyle(PhoneLook.dim).padding(.top, 12)
          ForEach(items) { item in
            HStack(alignment: .firstTextBaseline, spacing: 12) {
              Text(item.title).foregroundStyle(PhoneLook.ink.opacity(0.74)).frame(maxWidth: .infinity, alignment: .leading)
              Text(page.format.dayLabel(item.date)).foregroundStyle(PhoneLook.dim).fixedSize()
            }
            .look(PhoneText.note)
            .frame(minHeight: 32)
          }
        }
      }
    }
  }
}

/// Seven days: hours of focus, and hours of meetings beside them.
struct PhoneWeekChart: View {
  let bars: [ReviewPage.Bar]
  let selected: Date?
  let choose: (Date) -> Void
  @State private var shown = false
  @Environment(\.accessibilityReduceMotion) private var reduceMotion

  var body: some View {
    let most = max(1, bars.flatMap { [$0.focus, $0.meetings] }.max() ?? 1)
    HStack(spacing: 5) {
      ForEach(bars) { bar in
        let isOn = selected == bar.date, isToday = Calendar.current.isDateInToday(bar.date)
        Button {
          PhoneHaptics.selection()
          choose(bar.date)
        } label: {
          VStack(spacing: 6) {
            GeometryReader { box in
              let height = box.size.height - 6
              HStack(alignment: .bottom, spacing: 2) {
                UnevenRoundedRectangle(topLeadingRadius: 5, topTrailingRadius: 5).fill(isToday ? PhoneLook.sun : PhoneLook.ink.opacity(0.78)).frame(height: shown ? height * bar.focus / most : 0).frame(maxWidth: .infinity)
                UnevenRoundedRectangle(topLeadingRadius: 4, topTrailingRadius: 4).fill(PhoneLook.ink.opacity(0.26)).frame(height: shown ? height * bar.meetings / most : 0).frame(width: box.size.width * 0.26)
              }
              .frame(maxHeight: .infinity, alignment: .bottom)
              .padding(.horizontal, 5)
            }
            .frame(height: 150)
            .background(PhoneLook.ink.opacity(isOn ? 0.14 : 0.06), in: RoundedRectangle(cornerRadius: 10, style: .circular))
            .clipShape(RoundedRectangle(cornerRadius: 10, style: .circular))
            Text(isToday ? "Today" : bar.date.formatted(.dateTime.weekday(.abbreviated))).look(SerenityLook.TextStyle(size: 13, scalesWith: .footnote, growth: 1.2)).foregroundStyle(isOn ? PhoneLook.ink : PhoneLook.dim).lineLimit(1).minimumScaleFactor(0.7)
          }
          .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel("\(bar.date.formatted(.dateTime.weekday(.wide))), \(ReviewPage.hours(bar.focus)) hours of focus, \(ReviewPage.hours(bar.meetings)) hours of meetings")
        .accessibilityAddTraits(isOn ? .isSelected : [])
      }
    }
    .animation(SerenityLook.Motion.calm(SerenityLook.Motion.ease(0.9), reduceMotion), value: shown)
    .onAppear { shown = true }
  }
}

private struct PhoneFindingRow: View {
  @EnvironmentObject private var appState: AppState
  let finding: WeeklyFinding
  let page: ReviewPage
  let isOpen: Bool
  let toggle: () -> Void
  @State private var isWorking = false
  @State private var slots: [DateInterval]?
  @State private var chosen: Set<DateInterval> = []
  @State private var hasDraft = false

  private var accepted: WeeklyAcceptedAction? { page.review?.payload.liveActions.first { $0.findingId == finding.id } }

  var body: some View {
    VStack(alignment: .leading, spacing: 0) {
      Button(action: toggle) {
        VStack(alignment: .leading, spacing: 2) {
          Text(finding.title).look(PhoneText.row).foregroundStyle(PhoneLook.ink)
          Text(finding.body).look(PhoneText.note).foregroundStyle(PhoneLook.dim).lineLimit(isOpen ? nil : 2)
        }
        .multilineTextAlignment(.leading)
        .fixedSize(horizontal: false, vertical: true)
        .padding(.vertical, 12)
        .frame(maxWidth: .infinity, alignment: .leading)
        .contentShape(Rectangle())
      }
      .buttonStyle(.plain)
      .accessibilityElement(children: .combine)
      .accessibilityHint(isOpen ? "Closes" : "Shows what it comes from")
      if isOpen {
        VStack(alignment: .leading, spacing: 6) {
          ForEach(Array(finding.evidence.enumerated()), id: \.offset) { _, one in
            Text([[one.when, one.what].filter { !$0.isEmpty }.joined(separator: ", "), one.meta].filter { !$0.isEmpty }.joined(separator: ". ")).look(PhoneText.note).foregroundStyle(PhoneLook.ink.opacity(0.74)).fixedSize(horizontal: false, vertical: true)
          }
          if let accepted { done(accepted) } else if !page.isFinished { actions }
        }
        .padding(.bottom, 12)
        .transition(.opacity.combined(with: .offset(y: -6)))
      }
    }
    .padding(.horizontal, 14)
    .modifier(PhoneOpenCard(isOpen: isOpen))
    .padding(.horizontal, -14)
    .disabled(isWorking)
  }

  private func done(_ accepted: WeeklyAcceptedAction) -> some View {
    HStack(alignment: .firstTextBaseline) {
      Text(ReviewPage.accepted(accepted.action, remindersOn: appState.notificationsEnabled, format: page.format)).look(PhoneText.note).foregroundStyle(PhoneLook.ink).fixedSize(horizontal: false, vertical: true).frame(maxWidth: .infinity, alignment: .leading)
      Button("Undo") { work { await appState.undoReviewAction(accepted.id, weekKey: $0) } }.buttonStyle(PhoneQuietStyle(isStrong: true)).padding(.trailing, -12)
    }
  }

  @ViewBuilder
  private var actions: some View {
    if let slots {
      Text("Free over the next week").look(PhoneText.detail).foregroundStyle(PhoneLook.dim).padding(.top, 6)
      SerenityFlowLayout(spacing: 6) {
        ForEach(slots, id: \.self) { slot in
          Button("\(page.format.dayLabel(slot.start)), \(slot.start.formatted(date: .omitted, time: .shortened))") { if chosen.remove(slot) == nil { chosen.insert(slot) } }
            .buttonStyle(PhoneChoiceStyle(isOn: chosen.contains(slot)))
            .accessibilityAddTraits(chosen.contains(slot) ? .isSelected : [])
        }
      }
      HStack(spacing: 2) {
        Button(chosen.count == 1 ? "Book it" : "Book \(chosen.count)") {
          let times = chosen.sorted { $0.start < $1.start }
          self.slots = nil
          work { await appState.acceptFinding(finding.id, weekKey: $0, slots: times) }
        }
        .buttonStyle(PhoneLightStyle())
        .disabled(chosen.isEmpty)
        Button("Cancel") { self.slots = nil }.buttonStyle(PhoneQuietStyle())
      }
    } else {
      SerenityFlowLayout(spacing: 2) {
        if let title = finding.actionTitle, finding.action != nil { Button(title) { work { await appState.acceptFinding(finding.id, weekKey: $0) } }.buttonStyle(PhoneLightStyle()) }
        if case .bookFocus(_, _, let proposed) = finding.action {
          Button("Other times") {
            chosen = Set(proposed)
            slots = Array(Set(appState.otherFocusSlots(minutes: Int((proposed.first?.duration ?? Double(WeeklyRecap.focusSlotMinutes) * 60) / 60)) + proposed)).sorted { $0.start < $1.start }
          }
          .buttonStyle(PhoneQuietStyle())
        }
        if let task = appState.draftableTask(of: finding) {
          Button(hasDraft ? "Draft again" : "Draft the email") { work { _ in hasDraft = await appState.draftEmail(forTask: task) != nil } }.buttonStyle(PhoneQuietStyle())
        }
        Menu {
          ForEach(WeeklyFindingFeedback.Reason.allCases, id: \.self) { reason in
            Button(reason.label) { work { await appState.markFindingNotUseful(finding.id, reason: reason, weekKey: $0) } }
          }
        } label: { Text("Not useful").look(PhoneText.note).foregroundStyle(PhoneLook.dim).padding(.horizontal, 12).frame(minHeight: 44).contentShape(Rectangle()) }
      }
      .padding(.top, 6)
      if hasDraft { Text("The draft is in the task's notes, and copied. Nothing was sent.").look(PhoneText.detail).foregroundStyle(PhoneLook.dim).fixedSize(horizontal: false, vertical: true) }
    }
  }

  private func work(_ run: @escaping (String) async -> Void) {
    guard let key = page.review?.weekKey else { return }
    isWorking = true
    Task {
      await run(key)
      isWorking = false
    }
  }
}

// MARK: - Still open

private struct PhoneReviewOpen: View {
  @EnvironmentObject private var appState: AppState
  let page: ReviewPage

  var body: some View {
    let items = page.recap.carryOver
    VStack(alignment: .leading, spacing: 0) {
      if items.isEmpty || page.isFinished {
        Text(page.isFinished ? "The week is closed. What you decided has been done." : "Nothing is left hanging. Every task has a day, or none on purpose.").look(PhoneText.body).foregroundStyle(PhoneLook.dim).padding(.vertical, 8)
      } else {
        Text("These came with you. Give each one a day, or let it go. Nothing moves until you finish the review; what you let go is deleted then.").look(PhoneText.body).foregroundStyle(PhoneLook.ink.opacity(0.74)).fixedSize(horizontal: false, vertical: true).padding(.bottom, 6)
        ForEach(Array(items.enumerated()), id: \.element.taskId) { i, item in row(item).overlay(alignment: .top) { if i > 0 { PhoneLook.hairline.frame(height: 1) } } }
      }
    }
  }

  private func row(_ item: WeeklyRecap.CarryItem) -> some View {
    let choice = page.review?.payload.carry[item.taskId]
    let moved = item.moves == 0 ? nil : item.moves == 1 ? "moved once" : item.moves == 2 ? "moved twice" : "moved \(item.moves) times"
    let worked = item.focusHours > 0 ? "\(ReviewPage.hours(item.focusHours)) h of focus so far" : nil
    let note = [item.projectName, moved, worked, moved == nil && worked == nil ? "added \(page.format.date(item.createdAt))" : nil].compactMap { $0 }.joined(separator: ", ")
    return VStack(alignment: .leading, spacing: 10) {
      VStack(alignment: .leading, spacing: 1) {
        Text(item.title).look(PhoneText.row).foregroundStyle(PhoneLook.ink)
        Text(note.prefix(1).uppercased() + note.dropFirst()).look(PhoneText.detail).foregroundStyle(PhoneLook.dim)
      }
      .fixedSize(horizontal: false, vertical: true)
      SerenityFlowLayout(spacing: 6) {
        ForEach(WeeklyReviewPayload.CarryChoice.allCases, id: \.self) { one in
          Button(one == .drop ? "Let go" : WeeklyReview.carryLabel(one, now: Date())) { set(item, choice == one ? nil : one) }
            .buttonStyle(PhoneChoiceStyle(isOn: choice == one))
            .accessibilityAddTraits(choice == one ? .isSelected : [])
        }
      }
    }
    .padding(.vertical, 14)
  }

  private func set(_ item: WeeklyRecap.CarryItem, _ choice: WeeklyReviewPayload.CarryChoice?) {
    guard let key = page.review?.weekKey else { return }
    PhoneHaptics.selection()
    Task { await appState.updateWeeklyReview(weekKey: key) { $0.carry[item.taskId] = choice } }
  }
}

// MARK: - Goals

private struct PhoneReviewGoals: View {
  @EnvironmentObject private var appState: AppState
  @Environment(\.accessibilityReduceMotion) private var reduceMotion
  let page: ReviewPage
  @State private var openID: String?

  var body: some View {
    VStack(alignment: .leading, spacing: 0) {
      if page.goals.isEmpty { Text("No goal is under way.").look(PhoneText.body).foregroundStyle(PhoneLook.dim).padding(.vertical, 8) }
      ForEach(Array(page.goals.enumerated()), id: \.element.goalId) { i, goal in
        row(goal).overlay(alignment: .top) { if i > 0 { PhoneLook.hairline.frame(height: 1) } }
      }
    }
  }

  private func row(_ goal: WeeklyRecap.GoalChange) -> some View {
    let isOpen = openID == goal.goalId, note = page.review?.payload.goalNotes[goal.goalId] ?? ""
    return VStack(alignment: .leading, spacing: 8) {
      HStack(spacing: 12) {
        Button { withAnimation(SerenityLook.Motion.calm(SerenityLook.Motion.row, reduceMotion)) { openID = isOpen ? nil : goal.goalId } } label: {
          VStack(alignment: .leading, spacing: 1) {
            Text(goal.title).look(PhoneText.row).foregroundStyle(PhoneLook.ink)
            Text(page.line(goal)).look(PhoneText.detail).foregroundStyle(PhoneLook.dim)
            if !isOpen, !note.isEmpty { Text(note).look(PhoneText.note).foregroundStyle(PhoneLook.ink.opacity(0.74)).lineLimit(1) }
          }
          .multilineTextAlignment(.leading)
          .fixedSize(horizontal: false, vertical: true)
          .frame(maxWidth: .infinity, minHeight: 44, alignment: .leading)
          .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityElement(children: .combine)
        .accessibilityHint(page.isFinished ? "" : "Adds a note")
        if goal.kind == .target, !goal.needsSetup, !page.isFinished {
          Button(goal.isPaused ? "Resume" : "Pause") { pause(goal) }.buttonStyle(PhoneQuietStyle()).padding(.trailing, -12).accessibilityLabel("\(goal.isPaused ? "Resume" : "Pause") \(goal.title)")
        }
      }
      if goal.kind != .area, !goal.needsSetup {
        PhoneGainBar(before: goal.before.current / max(goal.after.target, 1), after: goal.after.current / max(goal.after.target, 1), expected: goal.isPaused ? nil : goal.after.expected.map { $0 / max(goal.after.target, 1) })
      }
      if isOpen, !page.isFinished {
        PhoneKeptField(prompt: "A note for the journal", text: note) { typed in
          guard let key = page.review?.weekKey else { return }
          Task { await appState.updateWeeklyReview(weekKey: key) { $0.goalNotes[goal.goalId] = typed.isEmpty ? nil : typed } }
        }
        .transition(.opacity)
      }
    }
    .padding(.vertical, 14)
  }

  /// At once, and said in the entry the review leaves.
  private func pause(_ goal: WeeklyRecap.GoalChange) {
    guard let key = page.review?.weekKey else { return }
    Task {
      if goal.isPaused { await appState.resumeGoal(id: goal.goalId) } else { await appState.pauseGoalForWeek(id: goal.goalId) }
      await appState.updateWeeklyReview(weekKey: key) { payload in
        payload.pausedGoalIds.removeAll { $0 == goal.goalId }
        if !goal.isPaused { payload.pausedGoalIds.append(goal.goalId) }
      }
    }
  }
}

/// How far a goal is, with the reviewed week's part of it bright.
private struct PhoneGainBar: View {
  let before: Double
  let after: Double
  let expected: Double?

  var body: some View {
    GeometryReader { box in
      let width = box.size.width, end = min(max(after, 0), 1) * width, start = min(min(max(before, 0), 1) * width, end)
      Capsule().fill(PhoneLook.ink.opacity(0.13))
      Capsule().fill(PhoneLook.ink.opacity(0.4)).frame(width: end)
      Capsule().fill(PhoneLook.ink).frame(width: end - start).offset(x: start)
      if let expected { Rectangle().fill(PhoneLook.sun).frame(width: 1.5, height: 13).offset(x: min(max(expected, 0), 1) * (width - 1.5), y: -4) }
    }
    .frame(height: 5)
    .padding(.vertical, 4)
    .accessibilityHidden(true)
  }
}

/// A field that gives back what was typed when it is left.
private struct PhoneKeptField: View {
  let prompt: String
  let keep: (String) -> Void
  private let was: String
  @State private var typed: String
  @FocusState private var isFocused: Bool

  init(prompt: String, text: String, keep: @escaping (String) -> Void) {
    self.prompt = prompt
    self.keep = keep
    was = text
    _typed = State(initialValue: text)
  }

  var body: some View {
    PhoneField(prompt: prompt, text: $typed, lines: 1...6)
      .focused($isFocused)
      .padding(.horizontal, 18)
      .padding(.vertical, 12)
      .frame(minHeight: 48)
      .overlay(RoundedRectangle(cornerRadius: 20, style: .circular).strokeBorder(PhoneLook.hairline, lineWidth: 1))
      .contentShape(Rectangle())
      .onTapGesture { isFocused = true }
      .onChange(of: isFocused) { if !isFocused { save() } }
      .onDisappear { save() }
  }

  private func save() {
    let text = typed.trimmingCharacters(in: .whitespacesAndNewlines)
    if text != was { keep(text) }
  }
}

// MARK: - Next week

private struct PhoneReviewNext: View {
  @EnvironmentObject private var appState: AppState
  @EnvironmentObject private var pages: PhonePages
  @Environment(\.accessibilityReduceMotion) private var reduceMotion
  let page: ReviewPage
  @State private var own = ""
  @State private var showsLines = false
  @State private var isSaving = false
  @FocusState private var isAdding: Bool

  private var payload: WeeklyReviewPayload { page.review?.payload ?? WeeklyReviewPayload() }

  var body: some View {
    VStack(alignment: .leading, spacing: 0) {
      Text(page.isFinished ? "Finished. This is what you picked." : "What would make this week a good one? Three at most.").look(PhoneText.body).foregroundStyle(PhoneLook.ink.opacity(0.74)).padding(.bottom, 10)
      picks
      if page.isFinished { finished } else { choosing }
    }
  }

  private var picks: some View {
    VStack(spacing: 8) {
      ForEach(0..<3, id: \.self) { n in
        let pick = payload.picks.indices.contains(n) ? payload.picks[n] : nil
        if pick != nil || !page.isFinished {
          Button { if let pick { update { $0.picks.removeAll { $0.id == pick.id } } } } label: {
            HStack(spacing: 16) {
              Text("\(n + 1)").look(SerenityLook.TextStyle(size: 22, weight: .light, scalesWith: .title2)).foregroundStyle(pick == nil ? PhoneLook.dim : PhoneLook.sun)
              if let pick {
                VStack(alignment: .leading, spacing: 1) {
                  Text(pick.title).look(SerenityLook.TextStyle(size: 16, weight: .medium, scalesWith: .callout)).foregroundStyle(PhoneLook.ink).lineLimit(3)
                  if !page.isFinished { Text(pick.effect).look(PhoneText.detail).foregroundStyle(PhoneLook.dim).lineLimit(2) }
                }
                .multilineTextAlignment(.leading)
              }
              Spacer(minLength: 0)
              if pick != nil, !page.isFinished { SerenityIconView(.close, size: 15).foregroundStyle(PhoneLook.dim) }
            }
            .padding(.horizontal, 18)
            .padding(.vertical, 10)
            .frame(maxWidth: .infinity, minHeight: 62)
            .background { RoundedRectangle(cornerRadius: 20, style: .circular).fill(PhoneLook.ink.opacity(pick == nil ? 0 : 0.09)) }
            .overlay { if pick == nil { RoundedRectangle(cornerRadius: 20, style: .circular).strokeBorder(PhoneLook.hairline, lineWidth: 1) } }
            .contentShape(Rectangle())
          }
          .buttonStyle(.plain)
          .allowsHitTesting(pick != nil && !page.isFinished)
          .accessibilityHidden(pick == nil)
          .accessibilityHint(pick == nil || page.isFinished ? "" : "Takes it out")
        }
      }
    }
  }

  @ViewBuilder
  private var choosing: some View {
    if payload.picks.count < 3 {
      VStack(spacing: 0) {
        ForEach(page.suggestions) { pick in
          Button { update { if $0.picks.count < 3 { $0.picks.append(pick) } } } label: {
            HStack(spacing: 14) {
              VStack(alignment: .leading, spacing: 1) {
                Text(pick.title).look(PhoneText.body).foregroundStyle(PhoneLook.ink)
                Text(pick.context).look(PhoneText.detail).foregroundStyle(PhoneLook.dim)
              }
              .multilineTextAlignment(.leading)
              .frame(maxWidth: .infinity, alignment: .leading)
              SerenityIconView(.plus, size: 18).foregroundStyle(PhoneLook.dim)
            }
            .padding(.vertical, 8)
            .frame(minHeight: 52)
            .overlay(alignment: .bottom) { PhoneLook.hairline.frame(height: 1) }
            .contentShape(Rectangle())
          }
          .buttonStyle(.plain)
          .accessibilityElement(children: .combine)
          .accessibilityHint("Picks it")
        }
      }
      .padding(.top, 10)
      HStack(spacing: 8) {
        PhoneRingField(prompt: "Or something else", text: $own).focused($isAdding).submitLabel(.done).onSubmit(add)
        Button("Add", action: add).buttonStyle(PhoneLightStyle())
      }
      .padding(.top, 14)
    }
    PhonePageHeading("In your words")
    PhoneKeptField(prompt: "Why it went as it did, or leave empty", text: payload.why) { typed in update { $0.why = typed } }
    lines
    Button(isSaving ? "Finishing…" : "Finish the review") {
      UIApplication.shared.sendAction(#selector(UIResponder.resignFirstResponder), to: nil, from: nil, for: nil)
      isSaving = true
      Task {
        // The field above gives back its text when it is left.
        try? await Task.sleep(for: .milliseconds(150))
        if let key = page.review?.weekKey { await appState.completeWeeklyReview(weekKey: key) }
        isSaving = false
        PhoneHaptics.success()
      }
    }
    .buttonStyle(PhoneSaveStyle())
    .disabled(isSaving || page.review == nil)
    .padding(.top, 20)
    if page.undecided > 0 { Text("\(page.undecided) still open. They stay as they are.").look(PhoneText.detail).foregroundStyle(PhoneLook.dim).frame(maxWidth: .infinity).padding(.top, 8) }
  }

  /// What the entry in the journal will hold. Nothing goes in that is not ticked.
  @ViewBuilder
  private var lines: some View {
    let all = page.journalLines, kept = Set(payload.keptLines)
    if !all.isEmpty {
      Button { withAnimation(SerenityLook.Motion.calm(SerenityLook.Motion.row, reduceMotion)) { showsLines.toggle() } } label: {
        HStack(spacing: 4) {
          Text("\(all.filter { kept.contains($0.id) }.count) of \(all.count) lines go in the journal").look(PhoneText.note)
          SerenityIconView(.down, size: 16).rotationEffect(.degrees(showsLines ? 180 : 0))
        }
        .foregroundStyle(PhoneLook.dim)
        .frame(minHeight: 44)
        .contentShape(Rectangle())
      }
      .buttonStyle(.plain)
      .padding(.top, 6)
      if showsLines {
        ForEach(all, id: \.id) { line in
          let isOn = kept.contains(line.id)
          Button { update { payload in if isOn { payload.keptLines.removeAll { $0 == line.id } } else { payload.keptLines.append(line.id) } } } label: {
            HStack(alignment: .top, spacing: 12) {
              PhoneNode(kind: .tick, isNow: false, isDone: isOn)
              Text(line.text).look(PhoneText.note).foregroundStyle(isOn ? PhoneLook.ink : PhoneLook.dim).multilineTextAlignment(.leading).fixedSize(horizontal: false, vertical: true)
              Spacer(minLength: 0)
            }
            .padding(.vertical, 8)
            .contentShape(Rectangle())
          }
          .buttonStyle(.plain)
          .accessibilityAddTraits(isOn ? .isSelected : [])
        }
      }
    }
  }

  private var finished: some View {
    VStack(alignment: .leading, spacing: 0) {
      PhonePageHeading("What changed")
      ForEach(Array(page.changes.enumerated()), id: \.offset) { Text($0.element).look(PhoneText.body).foregroundStyle(PhoneLook.ink).fixedSize(horizontal: false, vertical: true).padding(.vertical, 6) }
      if payload.journalEntryId != nil {
        Button("Open the journal") {
          pages.closeAll()
          appState.setSection(.journal)
        }
        .buttonStyle(PhoneQuietStyle())
        .padding(.leading, -12)
      }
    }
  }

  private func add() {
    let typed = own.trimmingCharacters(in: .whitespacesAndNewlines)
    guard !typed.isEmpty else { return isAdding = true }
    own = ""
    update { if $0.picks.count < 3 { $0.picks.append(ReviewPage.ownPick(typed.prefix(1).uppercased() + typed.dropFirst())) } }
  }

  private func update(_ change: @escaping (inout WeeklyReviewPayload) -> Void) {
    guard let key = page.review?.weekKey else { return }
    PhoneHaptics.selection()
    Task { await appState.updateWeeklyReview(weekKey: key, change) }
  }
}
#endif
