import SwiftUI

/// The week behind: what happened, what is still open, the goals, and three things for the next one.
struct DeskReviewPage: View {
  @EnvironmentObject private var appState: AppState
  @Environment(\.accessibilityReduceMotion) private var reduceMotion
  @State private var step = ReviewPage.Step.happened
  @State private var openWeek: String?

  private func calm(_ animation: Animation) -> Animation? { SerenityLook.Motion.calm(animation, reduceMotion) }

  var body: some View {
    let page = appState.reviewPage()
    ScrollViewReader { scroller in
      DeskPlainPage {
        DeskHeader(title: "Review", line: page.range + (page.isFinished ? ", finished" : ""), figureLine: "Focus", figure: ReviewPage.hours(page.recap.focus.hours), unit: "h") { EmptyView() }.id("top")
        DeskTiles(tiles: ReviewPage.Step.allCases.map { tile($0, page) }, selected: step.rawValue) { id in turn(to: ReviewPage.Step(rawValue: id) ?? .happened) }.padding(.top, 20)
        VStack(alignment: .leading, spacing: 0) {
          switch step {
          case .happened: DeskReviewHappened(page: page, before: appState.lastReviewLine(before: page))
          case .open: DeskReviewOpen(page: page)
          case .goals: DeskReviewGoals(page: page)
          case .next: DeskReviewNext(page: page)
          }
          if let next = next(page) {
            Button(next.name) {
              turn(to: next.step)
              withAnimation(calm(SerenityLook.Motion.ease(0.42))) { scroller.scrollTo("top", anchor: .top) }
            }
            .buttonStyle(DeskQuietStyle(look: .strong)).padding(.top, 22)
          }
        }
        .padding(.top, 22)
        .id(step)
        .transition(.opacity.combined(with: .offset(x: 22)))
        if step == .happened || step == .next { earlier(page) }
      }
    }
    .task {
      await appState.refreshAIWorkflows()
      await appState.refreshCoreWorkflowData()
    }
    .task(id: page.recap.weekStart) { await appState.prepareWeeklyReview(weekStart: page.recap.weekStart) }
  }

  private func turn(to next: ReviewPage.Step) { withAnimation(calm(SerenityLook.Motion.ease(0.38))) { step = next } }

  private func tile(_ step: ReviewPage.Step, _ page: ReviewPage) -> DeskTile {
    let number = page.number(step)
    let (name, unit) = switch step {
    case .happened: ("What happened", "finished")
    case .open: ("Still open", page.undecided == 0 ? "all settled" : "to settle")
    case .goals: ("Goals", number.unit.map { "\($0) on pace" } ?? "under way")
    case .next: ("Next week", "of 3 picked")
    }
    return DeskTile(id: step.rawValue, name: name, number: number.number, unit: unit)
  }

  private func next(_ page: ReviewPage) -> (step: ReviewPage.Step, name: String)? {
    switch step {
    case .happened: (.open, "On to what is still open")
    case .open: (.goals, "On to your goals")
    case .goals: (.next, "On to next week")
    case .next: nil
    }
  }

  @ViewBuilder
  private func earlier(_ page: ReviewPage) -> some View {
    let old = appState.weeklyReviews.filter { $0.completedAt != nil && $0.weekKey != page.review?.weekKey }.sorted { $0.weekStart > $1.weekStart }
    if !old.isEmpty {
      DeskHeading("Earlier weeks", top: 32)
      ForEach(old) { review in
        DeskOlderRow(title: ReviewPage.range(review.weekStart), preview: ReviewPage.summary(review), isOpen: openWeek == review.id, isFirst: review.id == old.first?.id, keepsPreview: true) {
          withAnimation(calm(SerenityLook.Motion.ease(0.3))) { openWeek = openWeek == review.id ? nil : review.id }
        } content: { DeskOldWeek(review: review) }
      }
    }
  }
}

private struct DeskOldWeek: View {
  let review: WeeklyReviewEntity

  var body: some View {
    let payload = review.payload
    VStack(alignment: .leading, spacing: 12) {
      part("Routines", payload.snapshot.routineLines)
      part("Goals", payload.snapshot.goals.map { "\($0.title): \($0.status.prefix(1).lowercased() + $0.status.dropFirst())" })
      part("What stood out", payload.findings.map(\.title))
      part("Picked for the week after", payload.picks.map(\.title))
      part("Changed", payload.actions.map { action in "\(action.title)\(action.undoneAt != nil ? ", taken back" : "")\(action.outcomeText.map { ". \($0)" } ?? "")" })
      part("In your words", payload.why.isEmpty ? [] : [payload.why])
    }
    .padding(.vertical, 4)
  }

  @ViewBuilder
  private func part(_ title: String, _ lines: [String]) -> some View {
    if !lines.isEmpty {
      HStack(alignment: .firstTextBaseline, spacing: 18) {
        Text(verbatim: title).look(DeskText.detail).foregroundStyle(DeskLook.dim).frame(width: 190, alignment: .leading)
        VStack(alignment: .leading, spacing: 4) {
          ForEach(Array(lines.enumerated()), id: \.offset) { Text(verbatim: $0.element).look(DeskText.body).foregroundStyle(DeskLook.mid).fixedSize(horizontal: false, vertical: true) }
        }
      }
    }
  }
}

// MARK: - What happened

private struct DeskReviewHappened: View {
  @EnvironmentObject private var appState: AppState
  @Environment(\.accessibilityReduceMotion) private var reduceMotion
  let page: ReviewPage
  let before: String?
  @State private var day: Date?
  @State private var openFinding: String?
  @State private var showsSources = false

  private func calm(_ change: () -> Void) { withAnimation(SerenityLook.Motion.calm(SerenityLook.Motion.ease(0.3), reduceMotion), change) }

  var body: some View {
    DeskWeekChart(bars: page.bars, selected: day) { tapped in calm { day = day == tapped ? nil : tapped } }
    HStack(spacing: 20) {
      key(DeskLook.ink.opacity(0.78), "Focus, \(ReviewPage.hours(page.recap.focus.hours)) h")
      key(DeskLook.ink.opacity(0.26), "Meetings, \(ReviewPage.hours(page.bars.reduce(0) { $0 + $1.meetings })) h")
    }
    .padding(.top, 12)
    if let day, let shown = page.recap.days.first(where: { $0.date == day }) { inside(shown) } else { week }
  }

  private func key(_ colour: Color, _ text: String) -> some View {
    HStack(spacing: 8) {
      RoundedRectangle(cornerRadius: 3, style: .continuous).fill(colour).frame(width: 9, height: 9)
      Text(verbatim: text).look(DeskText.detail).foregroundStyle(DeskLook.dim)
    }
  }

  @ViewBuilder
  private func inside(_ day: WeeklyRecap.Day) -> some View {
    let lines = page.lines(day)
    DeskHeading(DeskClock.long(day.date), top: 24)
    if lines.isEmpty { Text("A day off. Nothing finished, nothing missed.").look(DeskText.body).foregroundStyle(DeskLook.mid).padding(.vertical, 8) }
    ForEach(lines) { line in
      HStack(spacing: 13) {
        Group {
          switch line.kind {
          case .done: DeskTick(isOn: true).allowsHitTesting(false)
          case .focus: SerenityIconView(.focus, size: 17)
          case .meeting: SerenityIconView(.plan, size: 17)
          case .journal: SerenityIconView(.journal, size: 17)
          }
        }
        .foregroundStyle(DeskLook.dim)
        .frame(width: 18)
        .accessibilityHidden(true)
        Text(verbatim: line.title).look(DeskText.body).foregroundStyle(DeskLook.ink).fixedSize(horizontal: false, vertical: true).frame(maxWidth: .infinity, alignment: .leading)
        if !line.note.isEmpty { Text(verbatim: line.note).look(DeskText.detail).foregroundStyle(DeskLook.dim).lineLimit(1).fixedSize() }
      }
      .padding(.vertical, 6)
      .frame(minHeight: 38)
      .accessibilityElement(children: .combine)
    }
  }

  @ViewBuilder
  private var week: some View {
    if let before { Text(verbatim: before).look(DeskText.body).foregroundStyle(DeskLook.mid).fixedSize(horizontal: false, vertical: true).padding(.top, 18) }
    DeskHeading("What stands out", top: 24)
    if page.findings.isEmpty {
      Text(page.recap.hasPatterns ? "Nothing out of the ordinary." : "What repeats shows up after four weeks.").look(DeskText.body).foregroundStyle(DeskLook.mid).padding(.vertical, 6)
    }
    ForEach(page.findings) { finding in
      DeskFindingRow(finding: finding, page: page, isOpen: openFinding == finding.id) { calm { openFinding = openFinding == finding.id ? nil : finding.id } }
    }
    ForEach(page.hidden) { finding in
      HStack(spacing: 4) {
        Text(verbatim: "Hidden: \(finding.title)").look(DeskText.detail).foregroundStyle(DeskLook.dim).lineLimit(1)
        Button("Undo") { if let key = page.review?.weekKey { Task { await appState.undoNotUseful(finding.id, weekKey: key) } } }.buttonStyle(DeskQuietStyle(height: 28, padding: 8, text: DeskText.detail))
      }
      .frame(minHeight: 34)
    }
    DeskHeading("In numbers", top: 24)
    ForEach(Array(page.measures.enumerated()), id: \.element.id) { i, measure in
      HStack(spacing: 20) {
        VStack(alignment: .leading, spacing: 1) {
          Text(verbatim: measure.title).look(DeskText.row).foregroundStyle(DeskLook.ink)
          if !measure.note.isEmpty { Text(verbatim: measure.note).look(DeskText.detail).foregroundStyle(DeskLook.dim) }
        }
        .fixedSize(horizontal: false, vertical: true)
        .frame(maxWidth: .infinity, alignment: .leading)
        Text(verbatim: measure.value).look(DeskText.style(22, .light, tracking: -0.03, figure: true)).monospacedDigit().foregroundStyle(DeskLook.ink).lineLimit(1).fixedSize()
      }
      .padding(.vertical, 8)
      .frame(minHeight: 54)
      .overlay(alignment: .top) { if i > 0 { DeskLook.hairline.frame(height: 1) } }
      .accessibilityElement(children: .combine)
    }
    sources
  }

  @ViewBuilder
  private var sources: some View {
    Button { calm { showsSources.toggle() } } label: {
      HStack(spacing: 6) {
        Text(verbatim: page.sources)
        SerenityIconView(.down, size: 15).rotationEffect(.degrees(showsSources ? 0 : -90))
      }
    }
    .buttonStyle(DeskQuietStyle(look: .faint, height: 32, padding: 0, text: DeskText.detail))
    .padding(.top, 6)
    if showsSources {
      ForEach(WeeklyRecap.SourceItem.Kind.allCases, id: \.self) { kind in
        let items = page.recap.sourceItems.filter { $0.kind == kind }
        if !items.isEmpty {
          Text(verbatim: kind.title).look(DeskText.detail).foregroundStyle(DeskLook.dim).padding(.top, 12).padding(.bottom, 2)
          ForEach(items) { item in
            HStack(alignment: .firstTextBaseline, spacing: 12) {
              Text(verbatim: item.title).foregroundStyle(DeskLook.mid).lineLimit(1).frame(maxWidth: .infinity, alignment: .leading)
              Text(verbatim: page.format.dayLabel(item.date)).foregroundStyle(DeskLook.dim).fixedSize()
            }
            .look(DeskText.nav)
            .frame(minHeight: 26)
          }
        }
      }
    }
  }
}

/// Seven days: hours of focus, and hours of meetings beside them.
private struct DeskWeekChart: View {
  let bars: [ReviewPage.Bar]
  let selected: Date?
  let choose: (Date) -> Void
  @State private var hasRisen = false
  @Environment(\.accessibilityReduceMotion) private var reduceMotion

  var body: some View {
    let most = max(1, bars.flatMap { [$0.focus, $0.meetings] }.max() ?? 1)
    HStack(spacing: 8) {
      ForEach(Array(bars.enumerated()), id: \.element.id) { i, bar in
        Day(bar: bar, most: most, isOn: selected == bar.date, isUp: hasRisen || reduceMotion) { choose(bar.date) }
          .animation(SerenityLook.Motion.calm(SerenityLook.Motion.ease(0.6).delay(Double(i) * 0.05), reduceMotion), value: hasRisen)
      }
    }
    .onAppear { hasRisen = true }
  }

  private struct Day: View {
    let bar: ReviewPage.Bar
    let most: Double
    let isOn: Bool
    let isUp: Bool
    let choose: () -> Void
    @State private var isOver = false

    var body: some View {
      let isToday = Calendar.current.isDateInToday(bar.date)
      Button(action: choose) {
        VStack(alignment: .leading, spacing: 0) {
          GeometryReader { space in
            let wide = max(0, space.size.width - 3) * 2 / 3
            HStack(alignment: .bottom, spacing: 3) {
              UnevenRoundedRectangle(topLeadingRadius: 5, topTrailingRadius: 5, style: .continuous).fill(isToday ? DeskLook.accent : DeskLook.ink.opacity(0.78)).frame(width: wide, height: isUp ? space.size.height * bar.focus / most : 0)
              UnevenRoundedRectangle(topLeadingRadius: 4, topTrailingRadius: 4, style: .continuous).fill(DeskLook.ink.opacity(0.26)).frame(width: wide / 2, height: isUp ? space.size.height * bar.meetings / most : 0)
            }
            .frame(maxHeight: .infinity, alignment: .bottom)
          }
          .padding(EdgeInsets(top: 8, leading: 8, bottom: 0, trailing: 8))
          .frame(height: 132)
          .background(isOn || isOver ? DeskLook.pressed : DeskLook.raised)
          .clipShape(RoundedRectangle(cornerRadius: 10, style: .continuous))
          Text(verbatim: isToday ? "Today" : bar.date.formatted(.dateTime.weekday(.abbreviated))).look(DeskText.detail).foregroundStyle(isOn ? DeskLook.ink : DeskLook.dim).lineLimit(1).padding(EdgeInsets(top: 6, leading: 8, bottom: 0, trailing: 0))
        }
        .contentShape(Rectangle())
      }
      .buttonStyle(.plain)
      .deskHover($isOver)
      .accessibilityLabel("\(bar.date.formatted(.dateTime.weekday(.wide))), \(ReviewPage.hours(bar.focus)) hours of focus, \(ReviewPage.hours(bar.meetings)) hours of meetings")
      .accessibilityAddTraits(isOn ? .isSelected : [])
    }
  }
}

private struct DeskFindingRow: View {
  @EnvironmentObject private var appState: AppState
  @EnvironmentObject private var desk: DeskModel
  let finding: WeeklyFinding
  let page: ReviewPage
  let isOpen: Bool
  let turn: () -> Void
  @State private var isOver = false
  @State private var isWorking = false
  @State private var slots: [DateInterval]?
  @State private var chosen: Set<DateInterval> = []
  @State private var showsAllTimes = false
  @State private var hasDraft = false

  private var accepted: WeeklyAcceptedAction? { page.review?.payload.liveActions.first { $0.findingId == finding.id } }

  var body: some View {
    VStack(alignment: .leading, spacing: 0) {
      Button(action: turn) {
        VStack(alignment: .leading, spacing: 2) {
          Text(verbatim: finding.title).look(DeskText.field).foregroundStyle(DeskLook.ink)
          Text(verbatim: finding.body).look(DeskText.detail).foregroundStyle(DeskLook.dim).lineLimit(isOpen ? nil : 2)
        }
        .multilineTextAlignment(.leading)
        .fixedSize(horizontal: false, vertical: true)
        .padding(EdgeInsets(top: 11, leading: 12, bottom: 11, trailing: 12))
        .frame(maxWidth: .infinity, alignment: .leading)
        .contentShape(Rectangle())
      }
      .buttonStyle(.plain)
      .accessibilityValue(isOpen ? "Open" : "Closed")
      if isOpen {
        VStack(alignment: .leading, spacing: 9) {
          ForEach(Array(finding.evidence.enumerated()), id: \.offset) { _, one in
            Text(verbatim: [[one.when, one.what].filter { !$0.isEmpty }.joined(separator: ", "), one.meta].filter { !$0.isEmpty }.joined(separator: ". ")).look(DeskText.nav).foregroundStyle(DeskLook.mid).fixedSize(horizontal: false, vertical: true)
          }
          Group { if let accepted { done(accepted) } else if !page.isFinished { actions } }.padding(.top, 5)
        }
        .padding(EdgeInsets(top: 0, leading: 12, bottom: 12, trailing: 12))
        .transition(.opacity)
      }
    }
    .background(isOpen ? DeskLook.raised : isOver ? DeskLook.hover : .clear, in: RoundedRectangle(cornerRadius: 10, style: .continuous))
    .overlay { if isOpen { RoundedRectangle(cornerRadius: 10, style: .continuous).stroke(DeskLook.hairline, lineWidth: 1).allowsHitTesting(false) } }
    .deskHover($isOver)
    .padding(.horizontal, -12)
    .padding(.vertical, isOpen ? 6 : 0)
    .disabled(isWorking)
  }

  private func done(_ accepted: WeeklyAcceptedAction) -> some View {
    HStack(spacing: 8) {
      Text(verbatim: ReviewPage.accepted(accepted.action, remindersOn: appState.notificationsEnabled, format: page.format)).look(DeskText.body).foregroundStyle(DeskLook.ink).fixedSize(horizontal: false, vertical: true)
      Button("Undo") { work { await appState.undoReviewAction(accepted.id, weekKey: $0) } }.buttonStyle(DeskQuietStyle())
    }
  }

  @ViewBuilder
  private var actions: some View {
    if let slots {
      Text("Free over the next week").look(DeskText.detail).foregroundStyle(DeskLook.dim)
      SerenityFlowLayout(spacing: 4) {
        // Six are enough to choose from; one already chosen is never out of sight.
        ForEach(showsAllTimes ? slots : slots.enumerated().filter { $0.offset < 6 || chosen.contains($0.element) }.map(\.element), id: \.self) { slot in
          DeskFilter(name: "\(page.format.dayLabel(slot.start)), \(slot.start.formatted(date: .omitted, time: .shortened))", isOn: chosen.contains(slot)) { if chosen.remove(slot) == nil { chosen.insert(slot) } }
        }
        if !showsAllTimes, slots.count > 6 { DeskFilter(name: "More times", isOn: false) { showsAllTimes = true } }
      }
      HStack(spacing: 4) {
        Button(chosen.count == 1 ? "Book it" : "Book \(chosen.count)") {
          let times = chosen.sorted { $0.start < $1.start }
          self.slots = nil
          work { await appState.acceptFinding(finding.id, weekKey: $0, slots: times) }
        }
        .buttonStyle(DeskQuietStyle(look: .filled))
        .disabled(chosen.isEmpty)
        Button("Cancel") { self.slots = nil }.buttonStyle(DeskQuietStyle(look: .faint))
      }
    } else {
      SerenityFlowLayout(spacing: 6) {
        if let title = finding.actionTitle, finding.action != nil { Button(title) { work { await appState.acceptFinding(finding.id, weekKey: $0) } }.buttonStyle(DeskQuietStyle(look: .filled)) }
        if case .bookFocus(_, _, let proposed) = finding.action {
          Button("Other times") {
            chosen = Set(proposed)
            showsAllTimes = false
            slots = Array(Set(appState.otherFocusSlots(minutes: Int((proposed.first?.duration ?? Double(WeeklyRecap.focusSlotMinutes) * 60) / 60)) + proposed)).sorted { $0.start < $1.start }
          }
          .buttonStyle(DeskQuietStyle())
        }
        if let task = appState.draftableTask(of: finding) {
          Button(hasDraft ? "Draft again" : "Draft the email") { work { _ in hasDraft = await appState.draftEmail(forTask: task) != nil } }.buttonStyle(DeskQuietStyle())
        }
        DeskChip(id: "finding-\(finding.id)", text: "Not useful", isQuiet: true) {
          VStack(spacing: 0) {
            ForEach(WeeklyFindingFeedback.Reason.allCases, id: \.self) { reason in
              DeskMenuRow(title: reason.label) {
                desk.menu = nil
                work { await appState.markFindingNotUseful(finding.id, reason: reason, weekKey: $0) }
              }
            }
          }
        }
        .frame(minHeight: 30)
      }
      if hasDraft { Text("The draft is in the task's notes, and copied. Nothing was sent.").look(DeskText.detail).foregroundStyle(DeskLook.dim) }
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

private struct DeskReviewOpen: View {
  @EnvironmentObject private var appState: AppState
  let page: ReviewPage

  var body: some View {
    let items = page.recap.carryOver
    if items.isEmpty || page.isFinished {
      Text(page.isFinished ? "The week is closed. What you decided has been done." : "Nothing is left hanging. Every task has a day, or none on purpose.").look(DeskText.body).foregroundStyle(DeskLook.mid).padding(.vertical, 8)
    } else {
      Text("These came with you. Give each one a day, or let it go. Nothing moves until you finish the review; what you let go is deleted then.").look(DeskText.body).lineSpacing(3).foregroundStyle(DeskLook.mid).fixedSize(horizontal: false, vertical: true).padding(.bottom, 12)
      ForEach(items, id: \.taskId) { item in row(item) }
    }
  }

  private func row(_ item: WeeklyRecap.CarryItem) -> some View {
    let choice = page.review?.payload.carry[item.taskId]
    let moved = item.moves == 0 ? nil : item.moves == 1 ? "moved once" : item.moves == 2 ? "moved twice" : "moved \(item.moves) times"
    let worked = item.focusHours > 0 ? "\(ReviewPage.hours(item.focusHours)) h of focus so far" : nil
    let note = [item.projectName, moved, worked, moved == nil && worked == nil ? "added \(page.format.date(item.createdAt))" : nil].compactMap { $0 }.joined(separator: ", ")
    return HStack(spacing: 20) {
      VStack(alignment: .leading, spacing: 1) {
        Text(verbatim: item.title).look(DeskText.row).foregroundStyle(DeskLook.ink).help(item.title)
        Text(verbatim: note.prefix(1).uppercased() + note.dropFirst()).look(DeskText.detail).foregroundStyle(DeskLook.dim)
      }
      .lineLimit(1)
      .frame(maxWidth: .infinity, alignment: .leading)
      .accessibilityElement(children: .combine)
      HStack(spacing: 2) {
        ForEach(WeeklyReviewPayload.CarryChoice.allCases, id: \.self) { one in
          Button(one == .drop ? "Let go" : WeeklyReview.carryLabel(one, now: Date())) { set(item, choice == one ? nil : one) }
            .buttonStyle(DeskQuietStyle(look: choice == one ? .filled : .plain, padding: 11))
            .accessibilityAddTraits(choice == one ? .isSelected : [])
        }
      }
      .fixedSize()
    }
    .frame(minHeight: 60)
    .overlay(alignment: .top) { DeskLook.hairline.frame(height: 1) }
  }

  private func set(_ item: WeeklyRecap.CarryItem, _ choice: WeeklyReviewPayload.CarryChoice?) {
    guard let key = page.review?.weekKey else { return }
    Task { await appState.updateWeeklyReview(weekKey: key) { $0.carry[item.taskId] = choice } }
  }
}

// MARK: - Goals

private struct DeskReviewGoals: View {
  @EnvironmentObject private var appState: AppState
  @Environment(\.accessibilityReduceMotion) private var reduceMotion
  let page: ReviewPage
  @State private var openID: String?

  var body: some View {
    let days = Dictionary(appState.goalReports().map { ($0.id, $0.activityDays) }, uniquingKeysWith: { first, _ in first })
    if page.goals.isEmpty { Text("No goal is under way.").look(DeskText.body).foregroundStyle(DeskLook.mid).padding(.vertical, 8) }
    ForEach(Array(page.goals.enumerated()), id: \.element.goalId) { i, goal in
      row(goal, days: days[goal.goalId] ?? []).overlay(alignment: .top) { if i > 0 { DeskLook.hairline.frame(height: 1) } }
    }
    if !page.goals.isEmpty { Button("Open Goals") { appState.setSection(.goals) }.buttonStyle(DeskQuietStyle(look: .faint, padding: 0)).padding(.top, 8) }
  }

  private func row(_ goal: WeeklyRecap.GoalChange, days: [Int]) -> some View {
    let isOpen = openID == goal.goalId && !page.isFinished, note = page.review?.payload.goalNotes[goal.goalId] ?? ""
    return VStack(alignment: .leading, spacing: 0) {
      HStack(spacing: 24) {
        Button { withAnimation(SerenityLook.Motion.calm(SerenityLook.Motion.ease(0.3), reduceMotion)) { openID = isOpen ? nil : goal.goalId } } label: {
          VStack(alignment: .leading, spacing: 1) {
            Text(verbatim: goal.title).look(DeskText.row).foregroundStyle(DeskLook.ink).lineLimit(2)
            Text(verbatim: page.line(goal)).look(DeskText.detail).foregroundStyle(DeskLook.dim).lineLimit(1)
            if !isOpen, !note.isEmpty { Text(verbatim: note).look(DeskText.detail).foregroundStyle(DeskLook.mid).lineLimit(1) }
          }
          .multilineTextAlignment(.leading)
          .padding(.vertical, 9)
          .frame(maxWidth: .infinity, minHeight: 62, alignment: .leading)
          .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .disabled(page.isFinished)
        .help(page.isFinished ? "" : "Add a note")
        ZStack {
          Color.clear.frame(height: 1)
          if goal.kind == .area {
            HStack(spacing: 3) {
              ForEach(Array(days.suffix(14).enumerated()), id: \.offset) { _, count in RoundedRectangle(cornerRadius: 3, style: .continuous).fill(count > 0 ? DeskLook.ink.opacity(0.6) : DeskLook.pressed).frame(height: 14) }
            }
            .accessibilityHidden(true)
          } else if !goal.needsSetup {
            DeskGainBar(before: goal.before.current / max(goal.after.target, 1), after: goal.after.current / max(goal.after.target, 1), expected: goal.isPaused ? nil : goal.after.expected.map { $0 / max(goal.after.target, 1) })
          }
        }
        .frame(width: 220)
        ZStack(alignment: .leading) {
          Color.clear.frame(height: 1)
          if goal.kind == .target, !goal.needsSetup, !page.isFinished {
            Button(goal.isPaused ? "Resume" : "Pause") { pause(goal) }.buttonStyle(DeskQuietStyle(look: .faint, padding: 8)).accessibilityLabel("\(goal.isPaused ? "Resume" : "Pause") \(goal.title)")
          }
        }
        .frame(width: 74, alignment: .leading)
      }
      if isOpen {
        DeskKeptField(id: .own("review-goal-\(goal.goalId)"), placeholder: "A note for the journal", text: note) { typed in
          guard let key = page.review?.weekKey else { return }
          Task { await appState.updateWeeklyReview(weekKey: key) { $0.goalNotes[goal.goalId] = typed.isEmpty ? nil : typed } }
        }
        .padding(.bottom, 14)
        .transition(.opacity)
      }
    }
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
private struct DeskGainBar: View {
  let before: Double
  let after: Double
  let expected: Double?

  var body: some View {
    GeometryReader { box in
      let width = box.size.width, end = min(max(after, 0), 1) * width, start = min(min(max(before, 0), 1) * width, end)
      Capsule().fill(DeskLook.pressed)
      Capsule().fill(DeskLook.ink.opacity(0.38)).frame(width: end)
      Capsule().fill(DeskLook.ink).frame(width: end - start).offset(x: start)
      if let expected { Capsule().fill(DeskLook.accent).frame(width: 2, height: 10).offset(x: min(max(expected, 0), 1) * (width - 2), y: -3) }
    }
    .frame(height: 4)
    .accessibilityHidden(true)
  }
}

/// A field that gives back what was typed when it is left.
private struct DeskKeptField: View {
  let id: DeskFieldID
  let placeholder: String
  let keep: (String) -> Void
  private let was: String
  @State private var typed: String
  @EnvironmentObject private var desk: DeskModel

  init(id: DeskFieldID, placeholder: String, text: String, keep: @escaping (String) -> Void) {
    self.id = id
    self.placeholder = placeholder
    self.keep = keep
    was = text
    _typed = State(initialValue: text)
  }

  var body: some View {
    DeskRingField(id: id, placeholder: placeholder, text: $typed, height: 40, minLines: 2)
      .onChange(of: desk.focus) { old, now in if old == id, now != id { save() } }
      .onDisappear(perform: save)
  }

  private func save() {
    let text = typed.trimmingCharacters(in: .whitespacesAndNewlines)
    if text != was { keep(text) }
  }
}

// MARK: - Next week

private struct DeskReviewNext: View {
  @EnvironmentObject private var appState: AppState
  @EnvironmentObject private var desk: DeskModel
  @Environment(\.accessibilityReduceMotion) private var reduceMotion
  let page: ReviewPage
  @State private var own = ""
  @State private var showsLines = false
  @State private var isSaving = false

  private static let ownField = DeskFieldID.own("review-own")
  private var payload: WeeklyReviewPayload { page.review?.payload ?? WeeklyReviewPayload() }

  var body: some View {
    Text(page.isFinished ? "Finished. This is what you picked." : "What would make this week a good one? Three at most.").look(DeskText.body).foregroundStyle(DeskLook.mid).padding(.bottom, 10)
    HStack(spacing: 8) {
      ForEach(0..<(page.isFinished ? payload.picks.count : 3), id: \.self) { n in DeskPickCard(number: n + 1, pick: payload.picks.indices.contains(n) ? payload.picks[n] : nil, isFixed: page.isFinished) { pick in update { $0.picks.removeAll { $0.id == pick.id } } } }
    }
    .animation(SerenityLook.Motion.calm(SerenityLook.Motion.ease(0.4), reduceMotion), value: payload.picks.map(\.id))
    if page.isFinished { finished } else { choosing }
  }

  @ViewBuilder
  private var choosing: some View {
    if payload.picks.count < 3 {
      VStack(spacing: 0) {
        ForEach(page.suggestions) { pick in DeskSuggestionRow(pick: pick) { update { if $0.picks.count < 3 { $0.picks.append(pick) } } } }
      }
      .padding(EdgeInsets(top: 14, leading: -12, bottom: 0, trailing: -12))
      HStack(spacing: 6) {
        DeskRingField(id: Self.ownField, placeholder: "Or something else", text: $own, submit: add)
        Button("Add", action: add).buttonStyle(DeskQuietStyle(look: .faint))
      }
      .padding(.top, 14)
    }
    DeskHeading("In your words", top: 24)
    DeskKeptField(id: .own("review-why"), placeholder: "Why it went as it did, or leave empty", text: payload.why) { typed in update { $0.why = typed } }
    lines
    HStack(spacing: 10) {
      Button(isSaving ? "Finishing…" : "Finish the review", action: finish).buttonStyle(DeskQuietStyle(look: .strong)).disabled(isSaving || page.review == nil)
      if page.undecided > 0 { Text("\(page.undecided) still open. They stay as they are.").look(DeskText.detail).foregroundStyle(DeskLook.dim) }
    }
    .padding(.top, 22)
  }

  private func finish() {
    desk.focus = nil
    isSaving = true
    Task {
      // The field above gives back its text when it is left.
      try? await Task.sleep(for: .milliseconds(150))
      if let key = page.review?.weekKey { await appState.finishReview(weekKey: key) }
      isSaving = false
    }
  }

  /// What the entry in the journal will hold. Nothing goes in that is not ticked.
  @ViewBuilder
  private var lines: some View {
    let all = page.journalLines, kept = Set(payload.keptLines)
    if !all.isEmpty {
      Button { withAnimation(SerenityLook.Motion.calm(SerenityLook.Motion.ease(0.3), reduceMotion)) { showsLines.toggle() } } label: {
        HStack(spacing: 6) {
          Text("\(all.filter { kept.contains($0.id) }.count) of \(all.count) lines go in the journal")
          SerenityIconView(.down, size: 15).rotationEffect(.degrees(showsLines ? 0 : -90))
        }
      }
      .buttonStyle(DeskQuietStyle(look: .faint, height: 34, padding: 0, text: DeskText.detail))
      .padding(.top, 6)
      if showsLines {
        ForEach(all, id: \.id) { line in
          let isOn = kept.contains(line.id)
          Button { update { payload in if isOn { payload.keptLines.removeAll { $0 == line.id } } else { payload.keptLines.append(line.id) } } } label: {
            HStack(alignment: .top, spacing: 12) {
              DeskTick(isOn: isOn)
              Text(verbatim: line.text).look(DeskText.body).foregroundStyle(isOn ? DeskLook.ink : DeskLook.dim).multilineTextAlignment(.leading).fixedSize(horizontal: false, vertical: true)
              Spacer(minLength: 0)
            }
            .padding(.vertical, 7)
            .contentShape(Rectangle())
          }
          .buttonStyle(.plain)
          .accessibilityAddTraits(isOn ? .isSelected : [])
        }
      }
    }
  }

  @ViewBuilder
  private var finished: some View {
    DeskHeading("What changed", top: 24)
    ForEach(Array(page.changes.enumerated()), id: \.offset) { Text(verbatim: $0.element).look(DeskText.body).foregroundStyle(DeskLook.ink).fixedSize(horizontal: false, vertical: true).padding(.vertical, 6) }
    HStack(spacing: 0) {
      Button("Go to Today") { appState.setSection(.home) }
      if payload.journalEntryId != nil { Button("Open the journal") { appState.setSection(.journal) } }
    }
    .buttonStyle(DeskQuietStyle())
    .padding(EdgeInsets(top: 10, leading: -12, bottom: 0, trailing: 0))
  }

  private func add() {
    let typed = own.trimmingCharacters(in: .whitespacesAndNewlines)
    guard !typed.isEmpty else { return desk.focus = Self.ownField }
    own = ""
    update { if $0.picks.count < 3 { $0.picks.append(ReviewPage.ownPick(typed.prefix(1).uppercased() + typed.dropFirst())) } }
  }

  private func update(_ change: @escaping (inout WeeklyReviewPayload) -> Void) {
    guard let key = page.review?.weekKey else { return }
    Task { await appState.updateWeeklyReview(weekKey: key, change) }
  }
}

private struct DeskPickCard: View {
  let number: Int
  let pick: WeeklyReviewPayload.Pick?
  let isFixed: Bool
  let remove: (WeeklyReviewPayload.Pick) -> Void
  @State private var isOver = false

  var body: some View {
    let shape = RoundedRectangle(cornerRadius: 11, style: .continuous), canGo = pick != nil && !isFixed
    Button { if let pick { remove(pick) } } label: {
      VStack(alignment: .leading, spacing: 0) {
        HStack {
          Text("\(number)").look(DeskText.style(22, .light, figure: true)).foregroundStyle(pick == nil ? DeskLook.dim : DeskLook.accent)
          Spacer()
          if canGo, isOver { SerenityIconView(.close, size: 14).foregroundStyle(DeskLook.mid) }
        }
        .frame(height: 22)
        Spacer(minLength: 4)
        if let pick { Text(verbatim: pick.title).look(DeskText.row).foregroundStyle(DeskLook.ink).lineLimit(2).multilineTextAlignment(.leading) }
      }
      .padding(EdgeInsets(top: 12, leading: 14, bottom: 12, trailing: 14))
      .frame(maxWidth: .infinity, minHeight: 96, maxHeight: 96, alignment: .leading)
      .background(pick == nil ? .clear : DeskLook.pressed, in: shape)
      .overlay { if pick == nil { shape.strokeBorder(DeskLook.hairline, lineWidth: 1) } }
      .contentShape(Rectangle())
    }
    .buttonStyle(.plain)
    .allowsHitTesting(canGo)
    .deskHover($isOver)
    .help(canGo ? "\(pick?.effect ?? ""). Click to take it out" : "")
    .accessibilityHidden(pick == nil)
    .accessibilityHint(canGo ? "Takes it out" : "")
  }
}

private struct DeskSuggestionRow: View {
  let pick: WeeklyReviewPayload.Pick
  let choose: () -> Void
  @State private var isOver = false

  var body: some View {
    Button(action: choose) {
      HStack(spacing: 14) {
        Text(verbatim: pick.title).look(DeskText.body).foregroundStyle(DeskLook.ink).frame(maxWidth: .infinity, alignment: .leading)
        Text(verbatim: pick.context).look(DeskText.detail).foregroundStyle(DeskLook.dim).frame(maxWidth: 280, alignment: .trailing).fixedSize(horizontal: true, vertical: false)
        SerenityIconView(.plus, size: 16).foregroundStyle(isOver ? DeskLook.ink : DeskLook.dim)
      }
      .lineLimit(1)
      .padding(.horizontal, 12)
      .frame(minHeight: 38)
      .background(isOver ? DeskLook.hover : .clear, in: RoundedRectangle(cornerRadius: 8, style: .continuous))
      .contentShape(Rectangle())
    }
    .buttonStyle(.plain)
    .deskHover($isOver)
    .accessibilityHint("Picks it")
  }
}
