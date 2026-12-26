#if os(iOS)
import SwiftUI

/// A phone card: rounded panel with a hairline border.
struct PhoneCard<Content: View>: View {
  var padding = EdgeInsets(top: 14, leading: 16, bottom: 6, trailing: 16)
  @ViewBuilder var content: Content

  var body: some View {
    VStack(alignment: .leading, spacing: 0) {
      content
    }
    .padding(padding)
    .frame(maxWidth: .infinity, alignment: .leading)
    .background(SerenityPalette.panelBackground, in: RoundedRectangle(cornerRadius: 16, style: .continuous))
    .overlay(RoundedRectangle(cornerRadius: 16, style: .continuous).stroke(SerenityPalette.border, lineWidth: 1))
  }
}

struct PhoneCardHeader<Trailing: View>: View {
  let title: String
  @ViewBuilder var trailing: Trailing

  var body: some View {
    HStack(alignment: .center) {
      Text(title)
        .font(.system(size: 17, weight: .semibold))
        .accessibilityAddTraits(.isHeader)
      Spacer(minLength: 8)
      trailing
    }
    .frame(minHeight: 44)
  }
}

struct PhoneLinkButton: View {
  let title: String
  var tint = SerenityPalette.accent
  let action: () -> Void

  var body: some View {
    Button(title, action: action)
      .font(.system(size: 14, weight: .medium))
      .foregroundStyle(tint)
      .frame(minHeight: 44)
      .buttonStyle(.plain)
  }
}

/// A 44pt tick target around a drawn box.
struct PhoneTick: View {
  let isOn: Bool
  var round = false
  let label: String
  let action: () -> Void

  var body: some View {
    Button {
      PhoneHaptics.tick()
      action()
    } label: {
      SerenityCheckbox(isOn: isOn, size: 24, style: round ? .routine : .task)
        .frame(width: 44, height: 44)
        .contentShape(Rectangle())
    }
    .buttonStyle(.plain)
    .padding(.leading, -10)
    .accessibilityLabel(label)
    .accessibilityAddTraits(isOn ? [.isSelected] : [])
  }
}

struct PhoneRowDivider: View {
  var body: some View {
    Rectangle()
      .fill(SerenityPalette.thinBorder)
      .frame(height: 1)
  }
}

/// Small tinted button sized to its label, inside a 44pt touch target: the main action in a card.
struct PhoneTintedButton: View {
  let title: String
  var tint = SerenityPalette.accent
  let action: () -> Void

  var body: some View {
    Button(action: action) {
      Text(title)
        .font(.system(size: 14, weight: .semibold))
        .foregroundStyle(tint)
        .lineLimit(1)
        .padding(.horizontal, 14)
        .frame(height: 32)
        .background(tint.opacity(0.14), in: RoundedRectangle(cornerRadius: 9, style: .continuous))
        .frame(minHeight: 44)
        .contentShape(Rectangle())
    }
    .buttonStyle(.plain)
    .fixedSize()
  }
}

/// The alternative beside a tinted button: plain secondary text.
struct PhonePlainButton: View {
  let title: String
  var tint = SerenityPalette.textSecondary
  let action: () -> Void

  var body: some View {
    Button(action: action) {
      Text(title)
        .font(.system(size: 14, weight: tint == SerenityPalette.textSecondary ? .medium : .semibold))
        .foregroundStyle(tint)
        .lineLimit(1)
        .padding(.horizontal, 10)
        .frame(minHeight: 44)
        .contentShape(Rectangle())
    }
    .buttonStyle(.plain)
    .fixedSize()
  }
}

/// A titled list: small grey heading, then one card of rows.
struct PhoneTodayGroup<Trailing: View, Content: View>: View {
  var title: String?
  @ViewBuilder var trailing: Trailing
  @ViewBuilder var content: Content

  var body: some View {
    VStack(alignment: .leading, spacing: 8) {
      if let title {
        HStack(alignment: .firstTextBaseline) {
          Text(title)
            .font(.system(size: 13, weight: .semibold))
            .foregroundStyle(SerenityPalette.textSecondary)
            .accessibilityAddTraits(.isHeader)
          Spacer(minLength: 8)
          trailing
        }
        .padding(.horizontal, 4)
      }
      VStack(alignment: .leading, spacing: 0) {
        content
      }
      .frame(maxWidth: .infinity, alignment: .leading)
      .background(SerenityPalette.panelBackground, in: RoundedRectangle(cornerRadius: 16, style: .continuous))
      .overlay(RoundedRectangle(cornerRadius: 16, style: .continuous).stroke(SerenityPalette.border, lineWidth: 1))
    }
  }
}

extension PhoneTodayGroup where Trailing == EmptyView {
  init(title: String? = nil, @ViewBuilder content: () -> Content) {
    self.title = title
    self.trailing = EmptyView()
    self.content = content()
  }
}

/// The lead card: amber eyebrow, a title, one sentence, and its actions.
struct PhoneLeadCard<Actions: View>: View {
  let eyebrow: String
  let title: String
  var line: String?
  @ViewBuilder var actions: Actions

  var body: some View {
    VStack(alignment: .leading, spacing: 8) {
      Text(eyebrow.uppercased())
        .font(.system(size: 11, weight: .semibold))
        .tracking(1.2)
        .foregroundStyle(SerenityPalette.attention)
      Text(title)
        .font(.system(size: 20, weight: .semibold))
        .fixedSize(horizontal: false, vertical: true)
      if let line {
        Text(line)
          .font(.system(size: 14))
          .foregroundStyle(SerenityPalette.textSecondary)
          .fixedSize(horizontal: false, vertical: true)
      }
      HStack(spacing: 6) {
        actions
      }
    }
    .padding(EdgeInsets(top: 18, leading: 18, bottom: 6, trailing: 18))
    .frame(maxWidth: .infinity, alignment: .leading)
    .background(SerenityPalette.panelBackground, in: RoundedRectangle(cornerRadius: 18, style: .continuous))
    .overlay(RoundedRectangle(cornerRadius: 18, style: .continuous).stroke(SerenityPalette.border, lineWidth: 1))
  }
}

/// One row in a list card: a title, optional detail, and whatever sits on the right.
struct PhoneListRow<Leading: View, Trailing: View>: View {
  let title: String
  var detail: String?
  var detailTint = SerenityPalette.textSecondary
  @ViewBuilder var leading: Leading
  @ViewBuilder var trailing: Trailing

  var body: some View {
    HStack(spacing: 12) {
      leading
      VStack(alignment: .leading, spacing: 1) {
        Text(title)
          .font(.system(size: 15, weight: .medium))
          .foregroundStyle(SerenityPalette.textPrimary)
          .lineLimit(2)
        if let detail {
          Text(detail)
            .font(.system(size: 13))
            .foregroundStyle(detailTint)
            .lineLimit(2)
        }
      }
      .padding(.vertical, 6)
      Spacer(minLength: 4)
      trailing
    }
    .padding(.leading, 14)
    .padding(.trailing, 8)
    .frame(minHeight: 52)
    .contentShape(Rectangle())
  }
}

/// A row that opens something: title, a count or note, and a chevron.
struct PhoneLinkRow: View {
  let title: String
  var value: String?
  let action: () -> Void

  var body: some View {
    Button(action: action) {
      PhoneListRow(title: title) {
        EmptyView()
      } trailing: {
        if let value {
          Text(value)
            .font(.system(size: 13))
            .foregroundStyle(SerenityPalette.textSecondary)
            .lineLimit(1)
        }
        Image(systemName: "chevron.right")
          .font(.system(size: 13, weight: .semibold))
          .foregroundStyle(SerenityPalette.textSecondary.opacity(0.7))
          .frame(width: 22)
          .accessibilityHidden(true)
      }
    }
    .buttonStyle(.plain)
  }
}

/// What a row in the Today lists stands for. Rows are built per state, then drawn by one renderer.
enum PhoneTodayRow: Identifiable {
  case carried(TaskEntity)
  case task(TaskEntity, tomorrow: Bool)
  case routine(RoutineSummary)
  case watchBanner
  case link(id: String, title: String, value: String?, action: () -> Void)
  case attention(AttentionItem)
  case proposals([FocusProposal])
  case move(FocusMove)
  case suggestion(Suggestion)
  case slipping(SlippingTask)
  case catchUp(CatchUp)
  case goal(GoalReport)

  var id: String {
    switch self {
    case .carried(let task): return "carried-\(task.id)"
    case .task(let task, _): return "task-\(task.id)"
    case .routine(let summary): return "routine-\(summary.id)"
    case .watchBanner: return "watch-banner"
    case .link(let id, _, _, _): return "link-\(id)"
    case .attention(let item): return "attention-\(item.id)"
    case .proposals: return "proposals"
    case .move(let move): return "move-\(move.id)"
    case .suggestion(let item): return "suggestion-\(item.id)"
    case .slipping(let item): return "slipping-\(item.id)"
    case .catchUp(let item): return "catchup-\(item.id)"
    case .goal(let report): return "goal-\(report.id)"
    }
  }
}

struct PhoneTodayView: View {
  @EnvironmentObject private var appState: AppState
  @ObservedObject private var healthLink = PhoneHealthLink.shared
  @State private var splittingTask: TaskEditorDraft?
  @State private var standupPending = 0
  @State private var showFullPlan = false
  @State private var showStartFocus = false
  @State private var showTopThreePicker = false
  @State private var showSlackProposals = false
  @State private var extrasExpanded = false
  @State private var declinedFocusOffer: String?
  @State private var openRowID: String?

  var body: some View {
    TimelineView(.periodic(from: .now, by: 60)) { context in
      let now = context.date
      let phase = PhoneTodayLayout.phase(now: now, planned: isPlanned(now), hours: appState.dayHours)
      ScrollView {
        VStack(alignment: .leading, spacing: 14) {
          header(now)
          lead(phase, now: now)
          transientCards
          groups(phase, now: now)
          extrasGroup(phase, now: now)
          footer
        }
        .padding(.horizontal, 16)
        .padding(.top, 8)
        .padding(.bottom, 16)
      }
      .scrollDismissesKeyboard(.interactively)
      .refreshable { await appState.refreshCoreWorkflowData() }
      .onChange(of: phase) { _, _ in extrasExpanded = false }
    }
    .sheet(item: $splittingTask) { draft in
      PhoneTaskEditorSheet(draft: draft)
        .environmentObject(appState)
    }
    .onAppear {
      Task { await appState.refreshCoreWorkflowData() }
    }
    // On the page, not on a group: the routines group goes away in the evening once all are ticked.
    .phoneHealthRefresh(appState)
    .task(id: appState.tasks.count) {
      standupPending = await appState.standupPendingCount()
    }
    .sheet(isPresented: $showFullPlan) {
      NavigationStack {
        ScrollView {
          TodayPlanPanel()
            .padding(16)
        }
        .navigationTitle("Today's plan")
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
          ToolbarItem(placement: .confirmationAction) {
            Button("Done") { showFullPlan = false }
          }
        }
      }
      .environmentObject(appState)
      .presentationDragIndicator(.visible)
    }
    .sheet(isPresented: $showStartFocus) {
      NavigationStack {
        ScrollView { FocusStartPopover().padding(16) }
          .navigationTitle("Start focus")
          .navigationBarTitleDisplayMode(.inline)
      }
      .environmentObject(appState)
      .presentationDetents([.medium, .large])
      .presentationDragIndicator(.visible)
    }
    .sheet(isPresented: $showTopThreePicker) {
      PhoneTopThreePicker()
        .environmentObject(appState)
    }
    .sheet(isPresented: $showSlackProposals) {
      SlackProposalInboxView()
        .environmentObject(appState)
    }
  }

  // MARK: State

  /// A top three is set, or Plan my day was used today.
  private func isPlanned(_ now: Date) -> Bool {
    let key = RoutineDay.key(for: Calendar.current.startOfDay(for: now))
    return !appState.topThreeTasks(on: now).isEmpty || appState.dayPlanRequestedDay == key
  }

  // MARK: Lead

  @ViewBuilder
  private func lead(_ phase: PhoneTodayPhase, now: Date) -> some View {
    if let block = appState.activeFocusBlock {
      PhoneRunningFocusCard(block: block) { appState.isPhoneFocusPresented = true }
    } else {
      switch phase {
      case .morning: morningLead(now)
      case .day: dayLead(now)
      case .evening: eveningLead(now)
      }
    }
  }

  private func timeText(_ date: Date) -> String {
    date.formatted(date: .omitted, time: .shortened)
  }

  private func morningLead(_ now: Date) -> some View {
    let plan = TodayBriefing.planItems(tasks: appState.unsnoozedTasks, focusBlocks: appState.focusBlocks(on: now), day: now, now: now)
    let open = plan.untimed.filter { !$0.completed }.count
    let timed = plan.timed.filter { $0.kind == .task && !$0.isDone }.count
    return PhoneLeadCard(
      eyebrow: "Start the day · \(timeText(now))",
      title: "Set up today",
      line: PhoneTodayLayout.morningLine(dueToday: open + timed, timed: timed)
    ) {
      PhoneTintedButton(title: "Plan my day") { appState.planMyDay(now: now) }
      PhonePlainButton(title: "Pick top three") { showTopThreePicker = true }
    }
  }

  @ViewBuilder
  private func dayLead(_ now: Date) -> some View {
    let plan = TodayBriefing.planItems(tasks: appState.unsnoozedTasks, focusBlocks: appState.focusBlocks(on: now), day: now, now: now)
    if let next = PhoneNextUp.make(timed: plan.timed, untimed: [], now: now, limit: 1).rows.first {
      nextLead(next, now: now)
    } else {
      PhoneLeadCard(eyebrow: "Next", title: "Nothing else has a time today") {
        if !appState.showsDayPlan(now: now) {
          PhoneTintedButton(title: "Plan my day") { appState.planMyDay(now: now) }
          PhonePlainButton(title: "Start focus") { showStartFocus = true }
        } else {
          PhoneTintedButton(title: "Start focus") { showStartFocus = true }
        }
      }
    }
  }

  @ViewBuilder
  private func nextLead(_ next: PhoneNextUp.Row, now: Date) -> some View {
    let item = next.item
    let title = item.kind == .focus ? "Focus · \(item.title)" : item.title
    let blockID = item.kind == .focus ? String(item.id.dropFirst("focus-".count)) : nil
    let offer = blockID == nil && !next.isNow && declinedFocusOffer != item.id
      ? PhoneTodayLayout.focusMinutes(now: now, before: item.start)
      : nil
    let minutesAway = max(Int(item.start.timeIntervalSince(now) / 60), 1)
    let line = next.isNow
      ? "Under way, until \(timeText(item.end))."
      : "In \(TodayBriefing.durationText(minutes: Double(minutesAway))).\(offer == nil ? "" : " Room for one focus block before it.")"
    PhoneLeadCard(
      eyebrow: next.isNow ? "Now · until \(timeText(item.end))" : "Next · \(timeText(item.start))",
      title: title,
      line: line
    ) {
      if let blockID {
        PhoneTintedButton(title: "Start now") {
          Task {
            await appState.startFocusBlock(id: blockID)
            appState.isPhoneFocusPresented = true
          }
        }
      } else if let offer {
        PhoneTintedButton(title: "Start focus · \(offer) min") {
          Task { await appState.startFocus(title: "", minutes: offer, goalId: nil, now: Date()) }
        }
        PhonePlainButton(title: "Not now") { declinedFocusOffer = item.id }
      }
    }
  }

  @ViewBuilder
  private func eveningLead(_ now: Date) -> some View {
    if appState.isShutdownDone {
      PhoneLeadCard(eyebrow: "Your day · \(timeText(now))", title: "Day closed", line: "Tomorrow's top three are set.") {
        PhonePlainButton(title: "Open again") { appState.isShutdownPresented = true }
      }
    } else {
      let snapshot = PhoneDaySnapshot.make(
        tasks: appState.tasks,
        focusBlocks: appState.focusBlocks,
        routines: appState.routineSummaries(now: now),
        now: now
      )
      VStack(alignment: .leading, spacing: 12) {
        Text("YOUR DAY · \(timeText(now).uppercased())")
          .font(.system(size: 11, weight: .semibold))
          .tracking(1.2)
          .foregroundStyle(SerenityPalette.attention)
        HStack(alignment: .top, spacing: 12) {
          figure("\(snapshot.tasksDone)", snapshot.tasksDone == 1 ? "task done" : "tasks done")
          figure(snapshot.focusText, "in focus")
          figure(snapshot.routinesDue == 0 ? "None" : "\(snapshot.routinesDone) of \(snapshot.routinesDue)", "routines")
        }
      }
      .padding(18)
      .frame(maxWidth: .infinity, alignment: .leading)
      .background(SerenityPalette.panelBackground, in: RoundedRectangle(cornerRadius: 18, style: .continuous))
      .overlay(RoundedRectangle(cornerRadius: 18, style: .continuous).stroke(SerenityPalette.border, lineWidth: 1))
      .accessibilityElement(children: .combine)
    }
  }

  private func figure(_ value: String, _ label: String) -> some View {
    VStack(alignment: .leading, spacing: 2) {
      Text(value)
        .font(.system(size: 20, weight: .semibold))
        .monospacedDigit()
        .lineLimit(1)
        .minimumScaleFactor(0.7)
      Text(label)
        .font(.system(size: 12))
        .foregroundStyle(SerenityPalette.textSecondary)
    }
    .frame(maxWidth: .infinity, alignment: .leading)
  }

  @ViewBuilder
  private var transientCards: some View {
    if let progress = appState.captureCommandProgress {
      Label(progress.message, systemImage: "hourglass")
        .font(SerenityType.body)
        .foregroundStyle(SerenityPalette.textSecondary)
    }
    if let preview = appState.pendingCaptureDraft {
      CaptureDraftPreviewCard(preview: preview)
    }
    if let preview = appState.pendingAIQuickCapturePreview {
      AIQuickCapturePreviewCard(preview: preview)
    }
  }

  // MARK: Named groups

  @ViewBuilder
  private func groups(_ phase: PhoneTodayPhase, now: Date) -> some View {
    switch phase {
    case .morning: morningGroups(now)
    case .day: dayGroups(now)
    case .evening: eveningGroups(now)
    }
  }

  private func scheduledRoutines(_ now: Date) -> [RoutineSummary] {
    appState.routineSummaries(now: now).filter(\.isScheduledToday)
  }

  private func routineRows(_ summaries: [RoutineSummary]) -> [PhoneTodayRow] {
    (healthLink.notice != nil && !summaries.isEmpty ? [.watchBanner] : []) + summaries.map { .routine($0) }
  }

  private func attentionItems(_ now: Date) -> [AttentionItem] {
    TodayBriefing.attentionItems(
      inboxCount: appState.inboxTasks.count,
      overdueCount: appState.overdueTasks.count,
      goalReports: appState.goalReports(now: now),
      routineSummaries: appState.routineSummaries(now: now),
      pendingProposals: appState.slackProposals.filter { $0.status == .pending }.count,
      standupPending: standupPending,
      shutdownDue: TodayBriefing.shutdownDue(now: now, lastShutdownDay: appState.lastShutdownDay, hours: appState.dayHours),
      weeklyReviewDue: appState.isWeeklyReviewDue,
      inboxTitles: appState.inboxTasks.prefix(2).map(\.title)
    ).filter { !appState.isAttentionSnoozed($0.id, now: now) }
  }

  @ViewBuilder
  private func morningGroups(_ now: Date) -> some View {
    let carried = appState.overdueTasks
    if !carried.isEmpty {
      PhoneTodayGroup(title: "Carried over from yesterday") {
        rows(carried.map { .carried($0) })
      }
    }
    let starts = morningRows(now)
    if !starts.isEmpty {
      PhoneTodayGroup { rows(starts) }
    }
  }

  private func morningRows(_ now: Date) -> [PhoneTodayRow] {
    let attention = attentionItems(now)
    var starts: [PhoneTodayRow] = []
    if attention.contains(where: { $0.id == "standup" }) {
      starts.append(.link(id: "standup", title: "Stand-up", value: standupPending == 1 ? "1 thing" : "\(standupPending) things") {
        appState.setSection(.standup)
      })
    }
    if attention.contains(where: { $0.id == "weekly-review" }) {
      starts.append(.link(id: "review", title: "Weekly review is ready", value: nil) { appState.setSection(.review) })
    }
    return starts + routineRows(scheduledRoutines(now))
  }

  @ViewBuilder
  private func dayGroups(_ now: Date) -> some View {
    let topThree = appState.topThreeTasks(on: now)
    if !topThree.isEmpty {
      PhoneTodayGroup(title: "Top three · \(topThree.filter(\.completed).count) of \(topThree.count)") {
        rows(topThree.map { .task($0, tomorrow: false) })
      }
    }
    PhoneTodayGroup { rows(dayRows(now)) }
  }

  private func dayRows(_ now: Date) -> [PhoneTodayRow] {
    let overdue = appState.overdueTasks.count
    var rows: [PhoneTodayRow] = [.link(id: "plan", title: "Today's plan", value: nil) { showFullPlan = true }]
    if overdue > 0 {
      rows.append(.link(id: "overdue", title: "Tasks past their date", value: "\(overdue)") {
        appState.openActionHub(filter: .overdue)
      })
    }
    // Before the early shutdown row (or while it is snoozed), closing the day still has a way in.
    if !appState.isShutdownDone && !attentionItems(now).contains(where: { $0.id == "shutdown" }) {
      rows.append(.link(id: "close-day", title: "Close the day", value: nil) { appState.isShutdownPresented = true })
    }
    return rows + routineRows(scheduledRoutines(now))
  }

  /// Settled at shutdown: anything past its date plus today's unfinished tasks.
  private var stillOpen: [TaskEntity] {
    appState.overdueTasks + appState.todayTasks.filter { !$0.completed }
  }

  @ViewBuilder
  private func eveningGroups(_ now: Date) -> some View {
    let open = stillOpen
    if !open.isEmpty {
      PhoneTodayGroup(title: "Tasks still open · \(open.count)") {
        Button("Move all to tomorrow") { moveAllToTomorrow(open) }
          .font(.system(size: 13, weight: .semibold))
          .foregroundStyle(SerenityPalette.accent)
          .buttonStyle(.plain)
          .frame(minHeight: 44)
      } content: {
        rows(open.map { .task($0, tomorrow: true) })
      }
    }
    let unlogged = scheduledRoutines(now).filter { $0.today == nil }
    if !unlogged.isEmpty {
      PhoneTodayGroup(title: "Routines not logged · \(unlogged.count)") {
        rows(routineRows(unlogged))
      }
    }
    if !appState.isShutdownDone {
      PhoneTodayGroup(title: "Finish the day") {
        rows([
          .link(id: "tomorrow-three", title: "Pick tomorrow's top three", value: nil) { appState.isShutdownPresented = true },
          .link(id: "journal-line", title: "One line for the journal", value: wroteShutdownLine(now) ? "Written" : "Not written") {
            appState.isShutdownPresented = true
          },
        ])
      }
    }
  }

  private func wroteShutdownLine(_ now: Date) -> Bool {
    let dayStart = Calendar.current.date(byAdding: .hour, value: RoutineDay.rolloverHour, to: RoutineDay.current(now: now)) ?? now
    return appState.journalEntries.contains { $0.tags.contains("shutdown") && $0.createdAt >= dayStart }
  }

  private func moveAllToTomorrow(_ tasks: [TaskEntity]) {
    let calendar = Calendar.current
    let tomorrow = calendar.date(byAdding: .day, value: 1, to: calendar.startOfDay(for: Date())) ?? Date()
    let previous = tasks.map { ($0.id, $0.dueDate) }
    PhoneHaptics.tick()
    Task {
      for task in tasks { await appState.scheduleTask(id: task.id, on: tomorrow) }
      appState.offerUndo(tasks.count == 1 ? "Moved 1 task to tomorrow" : "Moved \(tasks.count) tasks to tomorrow") { [weak appState] in
        for (id, due) in previous {
          await appState?.adjustTask(id: id) { $0.dueDate = due }
        }
      }
    }
  }

  // MARK: Everything else, in one capped group

  private func extraRows(_ phase: PhoneTodayPhase, now: Date) -> [PhoneTodayRow] {
    typealias Urgency = PhoneTodayExtras.Urgency
    var rows: [(PhoneTodayRow, Urgency)] = []
    rows += appState.focusMoves(now: now).map { (.move($0), .clash) }

    let attention = attentionItems(now)
    let attentionGoalIDs = Set(attention.compactMap { item -> String? in
      if case .goal(let id) = item.destination { return id }
      return nil
    })
    for item in attention {
      switch item.destination {
      case .goal, .routine:
        if case .routine(let id) = item.destination,
           appState.routineSummaries(now: now).contains(where: { $0.routine.id == id && $0.isScheduledToday }) {
          continue
        }
        rows.append((.attention(item), .behind))
      case .inbox, .slackProposals:
        rows.append((.attention(item), .waiting))
      case .standup, .weeklyReview:
        if phase != .morning { rows.append((.attention(item), .ready)) }
      case .shutdown:
        if phase != .evening { rows.append((.attention(item), .ready)) }
      case .overdue:
        continue
      }
    }

    rows += appState.slippingTasks(now: now).map { (.slipping($0), .slipping) }
    rows += appState.catchUps(now: now).map { (.catchUp($0), .slipping) }
    let proposals = appState.focusProposals(now: now)
    if !proposals.isEmpty { rows.append((.proposals(proposals), .offer)) }
    rows += appState.pendingSuggestions.map { (.suggestion($0), .offer) }

    if phase == .evening {
      rows.append((.link(id: "plan", title: "Today's plan", value: nil) { showFullPlan = true }, .pace))
    }
    if phase == .day {
      let goals = appState.goalReports(now: now)
        .filter { $0.kind != .area && $0.goal.status == .active && !attentionGoalIDs.contains($0.id) }
        .sorted { $0.fraction > $1.fraction }
        .prefix(max(0, 3 - attentionGoalIDs.count))
      rows += goals.map { (.goal($0), .pace) }
    }
    return PhoneTodayExtras.sorted(rows) { $0.1 }.map(\.0)
  }

  @ViewBuilder
  private func extrasGroup(_ phase: PhoneTodayPhase, now: Date) -> some View {
    let all = extraRows(phase, now: now)
    if !all.isEmpty {
      let visible = PhoneTodayExtras.visible(all, expanded: extrasExpanded)
      PhoneTodayGroup {
        rows(visible.shown)
        if visible.hidden > 0 {
          PhoneRowDivider()
          Button {
            withAnimation(.easeOut(duration: 0.2)) { extrasExpanded = true }
          } label: {
            PhoneListRow(title: "Show \(visible.hidden) more") {
              EmptyView()
            } trailing: {
              Image(systemName: "chevron.down")
                .font(.system(size: 13, weight: .semibold))
                .foregroundStyle(SerenityPalette.textSecondary.opacity(0.7))
                .frame(width: 22)
                .accessibilityHidden(true)
            }
          }
          .buttonStyle(.plain)
        }
      }
    }
  }

  // MARK: Rows

  private func rows(_ items: [PhoneTodayRow]) -> some View {
    ForEach(Array(items.enumerated()), id: \.element.id) { index, item in
      if index > 0 { PhoneRowDivider() }
      row(item)
    }
  }

  @ViewBuilder
  private func row(_ item: PhoneTodayRow) -> some View {
    switch item {
    case .carried(let task):
      carriedRow(task)
    case .task(let task, let tomorrow):
      taskRow(task, tomorrow: tomorrow)
    case .routine(let summary):
      PhoneTodayRoutineRow(summary: summary)
    case .watchBanner:
      PhoneWatchTickBanner()
        .padding(.horizontal, 14)
    case .link(_, let title, let value, let action):
      PhoneLinkRow(title: title, value: value, action: action)
    case .attention(let attention):
      attentionRow(attention)
    case .proposals(let proposals):
      PhoneChoiceRow(
        title: proposals.count == 1 ? "A focus block fits today" : "\(proposals.count) focus blocks fit today",
        detail: proposals.map { "\($0.title), \(DayPlanText.range($0.start, $0.end))" }.joined(separator: " · "),
        primary: (DayPlanText.bookAll(proposals.count), { Task { await appState.bookFocus(proposals) } }),
        choices: [PhoneChoice(title: "Not today") { appState.dismissDayPlan() }]
      )
    case .move(let move):
      PhoneChoiceRow(
        title: "\(move.meeting) now overlaps \(move.title)",
        detail: "Move it to \(DayPlanText.range(move.to.start, move.to.end))?",
        primary: ("Move", { Task { await appState.applyFocusMove(move) } }),
        choices: [PhoneChoice(title: "Keep it where it is") { appState.keepFocusBlock(move) }]
      )
    case .suggestion(let suggestion):
      PhoneChoiceRow(
        title: suggestion.title,
        detail: "\(suggestion.source == .slack ? "Slack" : "GitHub") · \(suggestion.place.components(separatedBy: " · ").first ?? suggestion.place)",
        primary: ("Add", { Task { await appState.acceptSuggestion(suggestion) } }),
        choices: [PhoneChoice(title: "Dismiss", role: .destructive) { Task { await appState.dismissSuggestion(suggestion) } }]
      )
    case .slipping(let slipping):
      PhoneChoiceRow(
        title: slipping.task.title,
        detail: "Moved \(slipping.moves) times since \(slipping.since.formatted(.dateTime.day().month(.abbreviated)))",
        detailTint: SerenityPalette.attention,
        choices: [
          PhoneChoice(title: "Split it") {
            appState.splitSlippingTask(slipping)
            splittingTask = TaskEditorDraft(task: slipping.task)
          },
          PhoneChoice(title: "Book 45 min") { Task { await appState.bookSlippingFocus(slipping) } },
          PhoneChoice(title: "Drop it", role: .destructive) { Task { await appState.dropSlippingTask(slipping) } },
        ]
      )
    case .catchUp(let catchUp):
      PhoneChoiceRow(
        title: catchUp.title,
        detail: catchUp.reason,
        detailTint: SerenityPalette.attention,
        choices: [
          PhoneChoice(title: "Book 30 min tonight") { Task { await appState.bookCatchUp(catchUp) } },
          PhoneChoice(title: "Not now") { appState.skipCatchUp(catchUp) },
        ]
      )
    case .goal(let report):
      PhoneTodayGoalRow(report: report)
    }
  }

  private func carriedRow(_ task: TaskEntity) -> some View {
    let tomorrow = Snooze.tomorrow()
    let nextWeek = PhoneTaskList.nextWeek()
    return PhoneListRow(title: task.title, detail: appState.phoneTaskMeta(task)) {
      EmptyView()
    } trailing: {
      PhonePlainButton(title: "Today", tint: SerenityPalette.accent) {
        PhoneHaptics.tick()
        Task { await appState.scheduleTask(id: task.id, on: Date()) }
      }
      Menu {
        Button("Until tomorrow") { Task { await appState.snoozeTask(id: task.id, until: tomorrow) } }
        Button("Until next week") { Task { await appState.snoozeTask(id: task.id, until: nextWeek) } }
      } label: {
        Text("Later")
          .font(.system(size: 14, weight: .semibold))
          .foregroundStyle(SerenityPalette.accent)
          .padding(.horizontal, 10)
          .frame(minHeight: 44)
          .contentShape(Rectangle())
      }
      .accessibilityLabel("Snooze \(task.title)")
    }
  }

  private func taskRow(_ task: TaskEntity, tomorrow: Bool) -> some View {
    HStack(spacing: 2) {
      PhoneTick(isOn: task.completed, label: task.completed ? "Mark incomplete: \(task.title)" : "Mark complete: \(task.title)") {
        Task { await appState.toggleTaskCompletion(id: task.id) }
      }
      .padding(.leading, 14)
      VStack(alignment: .leading, spacing: 1) {
        Text(task.title)
          .font(.system(size: 15, weight: .medium))
          .strikethrough(task.completed, color: SerenityPalette.textSecondary)
          .foregroundStyle(task.completed ? SerenityPalette.textSecondary : SerenityPalette.textPrimary)
          .lineLimit(2)
        if let meta = appState.phoneTaskMeta(task) {
          Text(meta)
            .font(.system(size: 13))
            .foregroundStyle(SerenityPalette.textSecondary)
            .lineLimit(1)
        }
      }
      .padding(.vertical, 6)
      Spacer(minLength: 4)
      if tomorrow {
        PhonePlainButton(title: "Tomorrow", tint: SerenityPalette.accent) {
          let calendar = Calendar.current
          let day = calendar.date(byAdding: .day, value: 1, to: calendar.startOfDay(for: Date())) ?? Date()
          Task { await appState.scheduleTask(id: task.id, on: day) }
        }
        .padding(.trailing, 8)
      }
    }
    .frame(minHeight: 52)
  }

  private func attentionRow(_ item: AttentionItem) -> some View {
    let tomorrow = Snooze.tomorrow()
    let nextWeek = PhoneTaskList.nextWeek()
    return PhoneListRow(title: item.title, detail: item.reason, detailTint: item.isUrgent ? SerenityPalette.attention : SerenityPalette.textSecondary) {
      EmptyView()
    } trailing: {
      Image(systemName: "chevron.right")
        .font(.system(size: 13, weight: .semibold))
        .foregroundStyle(SerenityPalette.textSecondary.opacity(0.7))
        .frame(width: 22)
        .accessibilityHidden(true)
    }
    .background(SerenityPalette.panelBackground)
    .onTapGesture {
      guard openRowID == nil else {
        openRowID = nil
        return
      }
      open(item.destination)
    }
    .accessibilityElement(children: .combine)
    .accessibilityAddTraits(.isButton)
    .accessibilityAction { open(item.destination) }
    .accessibilityAction(named: "Snooze until tomorrow") { appState.snoozeAttention(id: item.id, until: tomorrow) }
    .accessibilityAction(named: "Snooze until next week") { appState.snoozeAttention(id: item.id, until: nextWeek) }
    .serenitySwipeActions(rowID: item.id, openRowID: $openRowID, actions: [
      SerenitySwipeAction(id: "tomorrow", title: "Tomorrow", systemImage: "moon.zzz", tint: SerenityPalette.accent) {
        appState.snoozeAttention(id: item.id, until: tomorrow)
      },
      SerenitySwipeAction(id: "next-week", title: "Next week", systemImage: "calendar", tint: Color.gray) {
        appState.snoozeAttention(id: item.id, until: nextWeek)
      },
    ])
    .contextMenu {
      Button(item.actionTitle) { open(item.destination) }
      Button("Snooze until tomorrow") { appState.snoozeAttention(id: item.id, until: tomorrow) }
      Button("Snooze until next week") { appState.snoozeAttention(id: item.id, until: nextWeek) }
    }
  }

  private func open(_ destination: AttentionItem.Destination) {
    switch destination {
    case .inbox: appState.isInboxTriagePresented = true
    case .shutdown: appState.isShutdownPresented = true
    case .weeklyReview: appState.setSection(.review)
    case .overdue: appState.openActionHub(filter: .overdue)
    case .slackProposals: showSlackProposals = true
    case .goal(let id):
      appState.focusedGoalID = id
      appState.setSection(.goals)
    case .routine(let id):
      appState.focusedRoutineID = id
      appState.setSection(.routines)
    case .standup: appState.setSection(.standup)
    }
  }

  // MARK: Header and footer

  private func header(_ now: Date) -> some View {
    HStack(alignment: .bottom, spacing: 12) {
      VStack(alignment: .leading, spacing: 2) {
        Text(now.formatted(.dateTime.weekday(.wide).day().month(.wide)).uppercased())
          .font(.system(size: 11, weight: .semibold))
          .tracking(0.9)
          .foregroundStyle(SerenityPalette.textSecondary)
        Text("Today")
          .font(.system(size: 34, weight: .bold))
          .accessibilityAddTraits(.isHeader)
      }
      Spacer()
      roundButton("magnifyingglass", label: "Search") { appState.openGlobalSearch() }
      roundButton("ellipsis", label: "More: routines, stand-up, weekly review, settings") {
        appState.isPhoneMorePresented = true
      }
    }
  }

  private func roundButton(_ symbol: String, label: String, action: @escaping () -> Void) -> some View {
    Button(action: action) {
      Image(systemName: symbol)
        .font(.system(size: 17, weight: .semibold))
        .foregroundStyle(SerenityPalette.textSecondary)
        .frame(width: 44, height: 44)
        .background(SerenityPalette.panelBackground, in: Circle())
        .overlay(Circle().stroke(SerenityPalette.border, lineWidth: 1))
    }
    .buttonStyle(.plain)
    .accessibilityLabel(label)
  }

  @ViewBuilder
  private var footer: some View {
    switch appState.iCloudSyncState {
    case .succeeded(let at, _, _):
      footerText("In step with your Mac · synced \(at.formatted(date: .omitted, time: .shortened))")
    case .syncing:
      footerText("Syncing with iCloud…")
    case .unavailable, .failed:
      footerText("iCloud sync is off, so this iPhone has its own copy")
    case .idle:
      EmptyView()
    }
  }

  private func footerText(_ text: String) -> some View {
    Text(text)
      .font(.system(size: 12))
      .foregroundStyle(SerenityPalette.textSecondary)
      .frame(maxWidth: .infinity)
      .padding(.top, 4)
  }
}

struct PhoneChoice {
  let title: String
  var role: ButtonRole?
  let action: () -> Void
}

/// A plain row whose choices open from a tap; the likeliest one can sit on the row as a tinted button.
struct PhoneChoiceRow: View {
  let title: String
  var detail: String?
  var detailTint = SerenityPalette.textSecondary
  var primary: (String, () -> Void)?
  let choices: [PhoneChoice]
  @State private var asking = false

  var body: some View {
    PhoneListRow(title: title, detail: detail, detailTint: detailTint) {
      EmptyView()
    } trailing: {
      if let primary {
        PhoneTintedButton(title: primary.0, action: primary.1)
      } else {
        Image(systemName: "chevron.right")
          .font(.system(size: 13, weight: .semibold))
          .foregroundStyle(SerenityPalette.textSecondary.opacity(0.7))
          .frame(width: 22)
          .accessibilityHidden(true)
      }
    }
    .onTapGesture { asking = true }
    .accessibilityElement(children: .contain)
    .accessibilityAction(named: "More choices") { asking = true }
    .confirmationDialog(title, isPresented: $asking, titleVisibility: .visible) {
      if let primary {
        Button(primary.0, action: primary.1)
      }
      ForEach(Array(choices.enumerated()), id: \.offset) { _, choice in
        Button(choice.title, role: choice.role, action: choice.action)
      }
    } message: {
      if let detail { Text(detail) }
    }
  }
}

/// A routine on Today: a green repeat mark, never a checkbox, and a small green Start or Log.
struct PhoneTodayRoutineRow: View {
  @EnvironmentObject private var appState: AppState
  let summary: RoutineSummary
  @State private var workoutRequest: PhoneWorkoutRequest?

  var body: some View {
    let tint = SerenityPalette.routineAccent
    PhoneListRow(title: summary.routine.title, detail: meta) {
      Image(systemName: "repeat")
        .font(.system(size: 15, weight: .semibold))
        .foregroundStyle(tint)
        .frame(width: 20)
        .accessibilityHidden(true)
    } trailing: {
      action(tint: tint)
    }
    .phoneWorkoutLauncher($workoutRequest)
  }

  @ViewBuilder
  private func action(tint: Color) -> some View {
    let title = summary.routine.title
    if summary.routine.isWorkout, let start = startTitle {
      PhoneTintedButton(title: start, tint: tint) {
        workoutRequest = appState.phoneWorkoutRequest(routineId: summary.routine.id)
      }
      .accessibilityLabel("\(start) \(title)")
    } else if summary.today == .done {
      PhonePlainButton(title: "Done", tint: tint) {
        PhoneHaptics.tick()
        Task { await appState.toggleRoutineDone(id: summary.routine.id) }
      }
      .accessibilityLabel("\(title) done today. Mark not done")
    } else if summary.today == .skipped {
      Text("Skipped")
        .font(.system(size: 13))
        .foregroundStyle(SerenityPalette.textSecondary)
        .padding(.trailing, 10)
    } else {
      PhoneTintedButton(title: "Log", tint: tint) {
        PhoneHaptics.tick()
        Task { await appState.toggleRoutineDone(id: summary.routine.id) }
      }
      .accessibilityLabel("Log \(title) for today")
    }
  }

  /// Start until ticked; Resume while a logged workout is open.
  private var startTitle: String? {
    let today = appState.todayWorkout(routineId: summary.routine.id)
    if let today, today.hasSets, !today.isFinished { return "Resume" }
    return summary.today == .done ? nil : "Start"
  }

  private var meta: String {
    if summary.routine.isWorkout, let line = appState.workoutRowSummary(routineId: summary.routine.id) { return line }
    if let progress = summary.weekProgress { return "\(progress.done) of \(progress.target) this week" }
    return summary.streak > 0 ? "\(summary.streakLabel) streak" : summary.phoneMeta
  }
}

/// A goal with its pace, and the one-tap log for goals logged by hand.
struct PhoneTodayGoalRow: View {
  @EnvironmentObject private var appState: AppState
  let report: GoalReport

  var body: some View {
    Button {
      appState.focusedGoalID = report.id
      appState.setSection(.goals)
    } label: {
      PhoneListRow(title: report.goal.title, detail: report.statusLabel, detailTint: report.statusTint) {
        EmptyView()
      } trailing: {
        if report.isManual, !report.needsSetup {
          PhoneTintedButton(title: "+\(report.amountPhrase(quickAmount))") {
            Task { await appState.phoneQuickLog(report, amount: quickAmount) }
          }
          .accessibilityLabel("Log \(report.amountPhrase(quickAmount)) for \(report.goal.title)")
        }
      }
    }
    .buttonStyle(.plain)
  }

  private var quickAmount: Double {
    if report.logsByOne { return 1 }
    let presets = report.logPresets
    return presets.count > 1 ? presets[1] : (presets.first ?? 1)
  }
}

/// Today's top three, picked from open tasks the way the evening shutdown picks tomorrow's.
struct PhoneTopThreePicker: View {
  @EnvironmentObject private var appState: AppState
  @Environment(\.dismiss) private var dismiss
  @State private var picks: [String] = []

  var body: some View {
    let candidates = appState.tasks
      .filter { !$0.completed }
      .sorted { ($0.dueDate ?? .distantFuture) < ($1.dueDate ?? .distantFuture) }
    NavigationStack {
      List {
        ForEach(candidates.prefix(12)) { task in
          let picked = picks.contains(task.id)
          Button {
            PhoneHaptics.selection()
            if let index = picks.firstIndex(of: task.id) {
              picks.remove(at: index)
            } else if picks.count < 3 {
              picks.append(task.id)
            }
          } label: {
            HStack(spacing: 12) {
              SerenityCheckbox(isOn: picked, size: 22)
              Text(task.title)
                .font(.system(size: 15, weight: .medium))
                .foregroundStyle(SerenityPalette.textPrimary)
                .lineLimit(2)
              Spacer(minLength: 4)
              if let due = task.dueDate {
                Text(SerenityDateText.due(due))
                  .font(.system(size: 13))
                  .foregroundStyle(SerenityPalette.textSecondary)
              }
            }
            .frame(minHeight: 44)
            .contentShape(Rectangle())
          }
          .buttonStyle(.plain)
          .disabled(!picked && picks.count >= 3)
          .accessibilityAddTraits(picked ? [.isSelected] : [])
        }
      }
      .navigationTitle("Today's top three")
      .navigationBarTitleDisplayMode(.inline)
      .toolbar {
        ToolbarItem(placement: .cancellationAction) {
          Button("Cancel") { dismiss() }
        }
        ToolbarItem(placement: .confirmationAction) {
          Button("Done") {
            let chosen = picks
            Task {
              await appState.setTopThree(taskIDs: chosen, for: Date())
              dismiss()
            }
          }
        }
      }
    }
    .presentationDragIndicator(.visible)
    .onAppear { picks = appState.topThreeTasks().map(\.id) }
  }
}

// MARK: - Focus

/// The session under way, as Today's lead card.
private struct PhoneRunningFocusCard: View {
  @EnvironmentObject private var appState: AppState
  let block: FocusBlockEntity
  let onOpen: () -> Void

  var body: some View {
    TimelineView(.periodic(from: .now, by: 1)) { context in
      running(block, now: context.date)
    }
  }

  private func running(_ block: FocusBlockEntity, now: Date) -> some View {
    let paused = block.status == .paused
    let todays = appState.focusBlocks(on: now)
    let position = (todays.firstIndex { $0.id == block.id } ?? 0) + 1
    return PhoneCard(padding: EdgeInsets(top: 16, leading: 16, bottom: 16, trailing: 16)) {
      VStack(alignment: .leading, spacing: 12) {
        HStack {
          Text(paused ? "PAUSED" : "FOCUS SESSION")
            .font(.system(size: 11, weight: .semibold))
            .tracking(0.9)
            .foregroundStyle(paused ? SerenityPalette.attention : SerenityPalette.accent)
          Spacer()
          Text("\(position) of \(todays.count) today")
            .font(.system(size: 13))
            .foregroundStyle(SerenityPalette.textSecondary)
        }
        HStack(alignment: .center) {
          Text(FocusBlockTiming.clockText(for: block, now: now))
            .font(.system(size: 40, weight: .semibold))
            .monospacedDigit()
            .opacity(paused ? 0.55 : 1)
            .accessibilityLabel(FocusBlockTiming.remainingText(for: block, now: now))
          Spacer()
          PhoneFocusPauseButton(block: block, diameter: 52)
        }
        VStack(alignment: .leading, spacing: 2) {
          Text(block.title)
            .font(.system(size: 17, weight: .semibold))
          Text(appState.phoneFocusCaption(block))
            .font(.system(size: 13))
            .foregroundStyle(SerenityPalette.textSecondary)
        }
        HStack(spacing: 8) {
          if !block.isOpenEnded {
            PhoneFocusNudge(block: block, minutes: -5)
            PhoneFocusNudge(block: block, minutes: 5)
          }
          Button("Finish") {
            PhoneHaptics.warning()
            Task { await appState.finishFocusBlock(id: block.id) }
          }
          .buttonStyle(SerenitySecondaryButtonStyle())
          Spacer(minLength: 0)
          PhoneTintedButton(title: "Open", action: onOpen)
            .accessibilityLabel("Open the focus session full screen")
        }
      }
    }
    .overlay(
      RoundedRectangle(cornerRadius: 16, style: .continuous)
        .stroke(paused ? SerenityPalette.border : SerenityPalette.accent.opacity(0.6), lineWidth: 1.5)
    )
  }
}

struct PhoneFocusPauseButton: View {
  @EnvironmentObject private var appState: AppState
  let block: FocusBlockEntity
  let diameter: CGFloat

  var body: some View {
    let paused = block.status == .paused
    Button {
      PhoneHaptics.tick()
      Task {
        if paused {
          await appState.resumeFocusBlock(id: block.id)
        } else {
          await appState.pauseFocusBlock(id: block.id)
        }
      }
    } label: {
      Image(systemName: paused ? "play.fill" : "pause.fill")
        .font(.system(size: diameter * 0.34, weight: .bold))
        .foregroundStyle(SerenityPalette.windowBackground)
        .frame(width: diameter, height: diameter)
        .background(Circle().fill(SerenityPalette.textPrimary))
    }
    .buttonStyle(.plain)
    .accessibilityLabel(paused ? "Resume focus" : "Pause focus")
  }
}

struct PhoneFocusNudge: View {
  @EnvironmentObject private var appState: AppState
  let block: FocusBlockEntity
  let minutes: Int

  var body: some View {
    Button(minutes < 0 ? "−\(-minutes) min" : "+\(minutes) min") {
      PhoneHaptics.selection()
      Task { await appState.extendFocusBlock(id: block.id, byMinutes: minutes) }
    }
    .buttonStyle(SerenitySecondaryButtonStyle())
    .accessibilityLabel(minutes < 0 ? "Five minutes shorter" : "Five minutes longer")
  }
}

extension AppState {
  /// "Serenity 1.0 · logs time to Deep work", from the session's goal or task.
  func phoneFocusCaption(_ block: FocusBlockEntity) -> String {
    var parts: [String] = []
    if let taskId = block.taskId,
       let task = tasks.first(where: { $0.id == taskId }),
       let projectId = task.projectId,
       let project = projects.first(where: { $0.id == projectId }) {
      parts.append(project.name)
    }
    if let goalID = block.goalId, let goal = goals.first(where: { $0.id == goalID }) {
      parts.append("logs time to \(goal.title)")
    } else {
      parts.append("logs time to every focus-time goal")
    }
    let text = parts.joined(separator: " · ")
    return text.prefix(1).uppercased() + text.dropFirst()
  }
}

/// Full-screen focus with a ring timer. Leaving it keeps the session running.
struct PhoneFocusScreen: View {
  @EnvironmentObject private var appState: AppState
  @Environment(\.dismiss) private var dismiss
  @State private var showLink = false
  @State private var confirmDelete = false

  var body: some View {
    Group {
      if let block = appState.activeFocusBlock {
        TimelineView(.periodic(from: .now, by: 1)) { context in
          content(block, now: context.date)
        }
        .sheet(isPresented: $showLink) {
          FocusLinkSheet(blockID: block.id)
            .environmentObject(appState)
        }
        .confirmationDialog("Delete this focus session?", isPresented: $confirmDelete, titleVisibility: .visible) {
          Button("Delete session", role: .destructive) {
            Task { await appState.deleteFocusBlock(id: block.id) }
          }
        } message: {
          Text(FocusEditSheet.deleteMessage(for: block))
        }
      } else {
        Color.clear.onAppear { dismiss() }
      }
    }
    .frame(maxWidth: .infinity, maxHeight: .infinity)
    .background(SerenityPalette.windowBackground.ignoresSafeArea())
    .onChange(of: appState.activeFocusBlock?.id) { _, id in
      if id == nil { dismiss() }
    }
  }

  private func content(_ block: FocusBlockEntity, now: Date) -> some View {
    let paused = block.status == .paused
    let todays = appState.focusBlocks(on: now)
    let position = (todays.firstIndex { $0.id == block.id } ?? 0) + 1
    let minutes = PhoneFocusRing.minutesSoFar(block, now: now)

    return ScrollView {
      VStack(spacing: 22) {
        HStack {
          Button {
            dismiss()
          } label: {
            Label("Today", systemImage: "chevron.left")
              .font(.system(size: 17, weight: .medium))
              .frame(minHeight: 44)
          }
          .buttonStyle(.plain)
          .foregroundStyle(SerenityPalette.accent)
          .accessibilityLabel("Back to Today, session keeps running")
          Spacer()
          Text("\(position) of \(todays.count) today")
            .font(.system(size: 13))
            .foregroundStyle(SerenityPalette.textSecondary)
        }

        ring(block, paused: paused, now: now)

        HStack(spacing: 28) {
          if !block.isOpenEnded { PhoneFocusNudge(block: block, minutes: -5) }
          PhoneFocusPauseButton(block: block, diameter: 72)
          if !block.isOpenEnded { PhoneFocusNudge(block: block, minutes: 5) }
        }

        VStack(spacing: 4) {
          Text(block.title)
            .font(.system(size: 22, weight: .semibold))
            .multilineTextAlignment(.center)
          Text(appState.phoneFocusCaption(block))
            .font(SerenityType.body)
            .foregroundStyle(SerenityPalette.textSecondary)
            .multilineTextAlignment(.center)
        }

        linked(block)

        VStack(spacing: 10) {
          Button("Finish and log \(minutes) min") {
            PhoneHaptics.warning()
            Task { await appState.finishFocusBlock(id: block.id) }
          }
          .buttonStyle(SerenityPrimaryButtonStyle())
          .frame(maxWidth: .infinity)
          Button("Link…") { showLink = true }
            .buttonStyle(SerenitySecondaryButtonStyle())
            .frame(maxWidth: .infinity)
          Text("Also on your Lock Screen and Dynamic Island")
            .font(.system(size: 13))
            .foregroundStyle(SerenityPalette.textSecondary)
          Button("Delete", role: .destructive) {
            if block.activeSeconds(at: Date()) < AppState.quickDeleteSeconds {
              Task { await appState.deleteFocusBlock(id: block.id) }
            } else {
              confirmDelete = true
            }
          }
          .frame(minHeight: 44)
        }
      }
      .padding(.horizontal, 20)
      .padding(.vertical, 8)
    }
  }

  private func ring(_ block: FocusBlockEntity, paused: Bool, now: Date) -> some View {
    let fraction = PhoneFocusRing.fraction(for: block, now: now)
    let tint = paused ? SerenityPalette.attention : SerenityPalette.accent
    return ZStack {
      Circle()
        .stroke(SerenityPalette.border, lineWidth: 12)
      Circle()
        .trim(from: 0, to: fraction)
        .stroke(tint, style: StrokeStyle(lineWidth: 12, lineCap: .round))
        .rotationEffect(.degrees(-90))
        .animation(.linear(duration: 1), value: fraction)
      VStack(spacing: 6) {
        Text(paused ? "Paused" : "Focus session")
          .font(.system(size: 13, weight: .semibold))
          .foregroundStyle(paused ? SerenityPalette.attention : SerenityPalette.textSecondary)
        Text(FocusBlockTiming.clockText(for: block, now: now))
          .font(.system(size: 52, weight: .semibold))
          .monospacedDigit()
          .opacity(paused ? 0.55 : 1)
          .minimumScaleFactor(0.6)
          .lineLimit(1)
        Text(endLine(block, now: now))
          .font(SerenityType.body)
          .foregroundStyle(SerenityPalette.textSecondary)
      }
      .padding(28)
    }
    .frame(width: 260, height: 260)
    .accessibilityElement(children: .ignore)
    .accessibilityLabel("\(paused ? "Paused" : "Focus session"), \(FocusBlockTiming.remainingText(for: block, now: now))")
  }

  private func endLine(_ block: FocusBlockEntity, now: Date) -> String {
    guard let end = PhoneFocusRing.endDate(for: block, now: now) else { return "No set length" }
    if FocusBlockTiming.remainingSeconds(for: block, now: now) < 0 {
      return FocusBlockTiming.remainingText(for: block, now: now)
    }
    return "ends \(end.formatted(date: .omitted, time: .shortened))"
  }

  @ViewBuilder
  private func linked(_ block: FocusBlockEntity) -> some View {
    let task = block.taskId.flatMap { id in appState.tasks.first { $0.id == id } }
    let entry = block.journalEntryId.flatMap { id in appState.journalEntries.first { $0.id == id } }
    if task != nil || entry != nil {
      PhoneCard {
        if let task {
          HStack(spacing: 6) {
            PhoneTick(isOn: task.completed, label: task.completed ? "Mark incomplete: \(task.title)" : "Mark complete: \(task.title)") {
              Task { await appState.toggleTaskCompletion(id: task.id) }
            }
            Text(task.title)
              .font(SerenityType.bodyLarge)
              .strikethrough(task.completed, color: SerenityPalette.textSecondary)
              .foregroundStyle(task.completed ? SerenityPalette.textSecondary : SerenityPalette.textPrimary)
            Spacer()
          }
          .frame(minHeight: 52)
        }
        if let entry {
          HStack(spacing: 12) {
            Image(systemName: "book.closed")
              .foregroundStyle(SerenityPalette.textSecondary)
              .accessibilityHidden(true)
            Text(entry.title ?? "Journal entry")
              .font(SerenityType.bodyLarge)
            Spacer()
          }
          .frame(minHeight: 52)
        }
      }
      .accessibilityLabel("Linked tasks")
    }
  }
}

/// A task with a tick, its project, and swipe to tomorrow, next week or delete.
struct PhoneTaskRow: View {
  @EnvironmentObject private var appState: AppState
  let task: TaskEntity
  @Binding var openRowID: String?
  var onOpen: ((TaskEntity) -> Void)?

  var body: some View {
    HStack(spacing: 6) {
      PhoneTick(isOn: task.completed, label: task.completed ? "Mark incomplete: \(task.title)" : "Mark complete: \(task.title)") {
        Task { await appState.toggleTaskCompletion(id: task.id) }
      }
      VStack(alignment: .leading, spacing: 1) {
        Text(task.title)
          .font(.system(size: 15, weight: .medium))
          .strikethrough(task.completed, color: SerenityPalette.textSecondary)
          .foregroundStyle(task.completed ? SerenityPalette.textSecondary : SerenityPalette.textPrimary)
          .lineLimit(2)
        if let meta = appState.phoneTaskMeta(task) {
          Text(meta)
            .font(.system(size: 13))
            .foregroundStyle(SerenityPalette.textSecondary)
            .lineLimit(1)
        }
      }
      .padding(.vertical, 8)
      Spacer(minLength: 0)
    }
    .frame(minHeight: 56)
    .contentShape(Rectangle())
    .onTapGesture { onOpen?(task) }
    .serenitySwipeActions(rowID: task.id, openRowID: $openRowID, actions: swipeActions)
  }

  private var swipeActions: [SerenitySwipeAction] {
    let calendar = Calendar.current
    let tomorrow = calendar.date(byAdding: .day, value: 1, to: calendar.startOfDay(for: Date())) ?? Date()
    let nextWeek = PhoneTaskList.nextWeek()
    let deleted = task
    // Done is the tick on the row itself, so the swipe keeps to moving and deleting.
    return [
      SerenitySwipeAction(id: "tomorrow", title: "Tomorrow", systemImage: "sunrise", tint: SerenityPalette.accent) {
        Task { await appState.scheduleTask(id: task.id, on: tomorrow) }
      },
      SerenitySwipeAction(id: "week", title: "Next week", systemImage: "calendar", tint: Color.gray) {
        Task { await appState.scheduleTask(id: task.id, on: nextWeek) }
      },
      SerenitySwipeAction(id: "delete", title: "Delete", systemImage: "trash", tint: Color.red) {
        PhoneHaptics.warning()
        Task {
          await appState.deleteTask(id: deleted.id)
          appState.offerUndo("Deleted “\(deleted.title)”") { [weak appState] in
            await appState?.restoreTask(deleted)
          }
        }
      },
    ]
  }
}

extension AppState {
  /// "Serenity 1.0 · due Thu", or nil when there is nothing worth a second line.
  func phoneTaskMeta(_ task: TaskEntity, now: Date = Date()) -> String? {
    var parts: [String] = []
    if let projectId = task.projectId, let project = projects.first(where: { $0.id == projectId }) {
      parts.append(project.name)
    }
    if let due = task.dueDate, !Calendar.current.isDate(due, inSameDayAs: now) {
      parts.append(SerenityDateText.due(due, now: now))
    }
    return parts.isEmpty ? nil : parts.joined(separator: " · ")
  }
}

// MARK: - Routines

struct PhoneRoutineDots: View {
  let marks: [RoutineDayMark]

  var body: some View {
    HStack(spacing: 3) {
      ForEach(Array(marks.enumerated()), id: \.offset) { _, mark in
        RoundedRectangle(cornerRadius: 2, style: .continuous)
          .fill(color(mark))
          .overlay(RoundedRectangle(cornerRadius: 2).stroke(mark == .open ? SerenityPalette.textSecondary : Color.clear, lineWidth: 1))
          .frame(width: 8, height: 8)
      }
    }
    .accessibilityHidden(true)
  }

  private func color(_ mark: RoutineDayMark) -> Color {
    switch mark {
    case .done: return SerenityPalette.routineAccent
    case .skipped: return SerenityPalette.attention.opacity(0.7)
    case .missed: return SerenityPalette.border
    case .open: return Color.clear
    case .off: return SerenityPalette.thinBorder
    }
  }
}

extension RoutineSummary {
  /// "Morning · 5 a week".
  var phoneMeta: String {
    let time: String
    switch routine.timeOfDay {
    case .morning: time = "Morning"
    case .afternoon: time = "Afternoon"
    case .evening: time = "Evening"
    case .anytime: time = "Any time"
    }
    return "\(time) · \(routine.schedule.title)"
  }
}

// MARK: - Goals

extension AppState {
  /// Logs a check-in and offers Undo, which removes that one check-in.
  func phoneQuickLog(_ report: GoalReport, amount: Double, note: String? = nil) async {
    let before = Set((goals.first { $0.id == report.goal.id }?.config.checkIns ?? []).map(\.id))
    await checkInGoal(id: report.goal.id, amount: amount, note: note)
    guard let added = goals.first(where: { $0.id == report.goal.id })?.config.checkIns?.first(where: { !before.contains($0.id) }) else { return }
    PhoneHaptics.success()
    offerUndo(amount == 0 ? "Logged on \(report.goal.title)" : "Logged \(report.amountPhrase(amount)) on \(report.goal.title)") { [weak self] in
      await self?.removeGoalCheckIn(goalID: report.goal.id, checkInID: added.id)
    }
  }
}

#endif
