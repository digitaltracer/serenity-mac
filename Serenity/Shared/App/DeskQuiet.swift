import SwiftUI

/// Something Today points out: what it is, why, and what can be done about it.
struct DeskQuietItem: Identifiable {
  struct Choice: Identifiable {
    let title: String
    let run: () -> Void
    var id: String { title }
  }

  let id: String
  let urgency: PhoneTodayExtras.Urgency
  let title: String
  var reason: String?
  /// The likeliest first.
  let choices: [Choice]
}

@MainActor
enum DeskQuiet {
  static func items(_ appState: AppState, desk: DeskModel, standupPending: Int, now: Date) -> [DeskQuietItem] {
    typealias Choice = DeskQuietItem.Choice
    let phase = PhoneTodayLayout.phase(now: now, planned: !appState.topThreeTasks(on: now).isEmpty || appState.showsDayPlan(now: now), hours: appState.dayHours)
    var items: [DeskQuietItem] = []
    func add(_ id: String, _ urgency: PhoneTodayExtras.Urgency, _ title: String, _ reason: String? = nil, _ choices: Choice...) {
      items.append(DeskQuietItem(id: id, urgency: urgency, title: title, reason: reason, choices: choices))
    }
    func later(_ id: String) -> Choice { Choice(title: "Not today") { appState.snoozeAttention(id: id, until: Snooze.tomorrow()) } }

#if os(macOS)
    let device = "this Mac"
#else
    let device = "this iPad"
#endif
    if let trouble = appState.syncWatch.trouble, !appState.isAttentionSnoozed("sync-\(device)", now: now) {
      let words = trouble.words(device: device, now: now)
      add("sync-\(device)", .clash, words.title, words.reason, Choice(title: "Open sync settings") { appState.setSection(.integrations) }, later("sync-\(device)"))
    }
    for move in appState.focusMoves(now: now) {
      add("move-\(move.id)", .clash, "\(move.meeting) overlaps your focus", "\(move.title) could move to \(DayPlanText.range(move.to.start, move.to.end)).",
          Choice(title: "Move it") { Task { await appState.applyFocusMove(move) } }, Choice(title: "Keep it") { appState.keepFocusBlock(move) })
    }

    let attention = TodayBriefing.attentionItems(
      inboxCount: appState.inboxTasks.count, overdueCount: 0, goalReports: appState.goalReports(now: now), routineSummaries: appState.routineSummaries(now: now),
      pendingProposals: appState.slackProposals.filter { $0.status == .pending }.count, standupPending: standupPending,
      shutdownDue: TodayBriefing.shutdownDue(now: now, lastShutdownDay: appState.lastShutdownDay, hours: appState.dayHours),
      weeklyReviewDue: appState.isWeeklyReviewDue, inboxTitles: appState.inboxTasks.prefix(2).map(\.title)
    )
    for item in attention where !appState.isAttentionSnoozed(item.id, now: now) {
      switch item.destination {
      case .goal(let id):
        add(item.id, .behind, item.title, item.reason, Choice(title: "Open goal") { desk.openGoal(id, in: appState) }, later(item.id))
      case .routine(let id): add(item.id, .behind, item.title, item.reason, Choice(title: "See routine") { appState.openRoutine(id) }, later(item.id))
      case .inbox: add(item.id, .waiting, item.title, item.reason, Choice(title: item.actionTitle) { appState.isInboxTriagePresented = true }, later(item.id))
      case .slackProposals: add(item.id, .waiting, item.title, item.reason, Choice(title: "Review") { desk.showAll(); appState.setSection(.actionHub) }, later(item.id))
      case .standup: add(item.id, .ready, "Stand-up is ready", item.reason, Choice(title: "Open") { appState.setSection(.standup) }, later(item.id))
      case .weeklyReview: add(item.id, .ready, item.title, item.reason, Choice(title: "Open") { appState.setSection(.review) }, later(item.id))
      case .shutdown: add(item.id, .behind, item.title, figures(appState, now), Choice(title: "Close the day") { appState.isShutdownPresented = true }, later(item.id))
      // Late tasks are on the list itself.
      case .overdue: continue
      }
    }

    let review = appState.todayReviewInsight(now: now)
    if let highlight = review.highlight, !appState.isAttentionSnoozed("highlight-\(highlight.findingId)", now: now) {
      add("highlight-\(highlight.findingId)", .behind, highlight.title, ([highlight.body] + highlight.evidence.map { "\($0.when): \($0.what)" }).joined(separator: "\n"),
          Choice(title: "Start 10 minutes") { Task { await appState.startFocus(title: appState.task(highlight.taskId)?.title ?? "Focus", minutes: 10, goalId: nil, taskId: highlight.taskId) } },
          Choice(title: "Mark done") { desk.tick(highlight.taskId, in: appState) }, later("highlight-\(highlight.findingId)"))
    }
    if !review.checkIn.isEmpty {
      add("check-in", .ready, "Mid-week check on Monday's \(review.checkIn.count == 1 ? "change" : "\(review.checkIn.count) changes")", review.checkIn.map { "\($0.title): \($0.text)" }.joined(separator: "\n"),
          Choice(title: "Got it") { Task { await appState.dismissReviewCheckIn(weekKey: review.weekKey) } }, Choice(title: "Last week's review") { appState.setSection(.review) })
    }

    for (id, hint) in review.routineHints.sorted(by: { $0.key < $1.key }) where !appState.isAttentionSnoozed("hint-\(id)", now: now) {
      let see = Choice(title: "See routine") { appState.openRoutine(id) }
      let offer = hint.offerFindingId.map { finding in Choice(title: "Remind at 8:30 after late evenings") { Task { await appState.acceptFinding(finding, weekKey: review.weekKey) } } }
      items.append(DeskQuietItem(id: "hint-\(id)", urgency: .behind, title: appState.routine(id: id)?.title ?? "A routine", reason: hint.text, choices: [offer ?? see, later("hint-\(id)")]))
    }
    for (id, hint) in review.goalHints.sorted(by: { $0.key < $1.key }) where !appState.isAttentionSnoozed("hint-\(id)", now: now) {
      add("hint-\(id)", .behind, appState.goals.first { $0.id == id }?.title ?? "A goal", hint,
          Choice(title: "Open goal") { desk.openGoal(id, in: appState) }, later("hint-\(id)"))
    }

    let left = appState.overdueTasks.filter { !WeeklyRecap.isCalendarEvent($0) } + appState.todayTasks.filter { !$0.completed && !WeeklyRecap.isCalendarEvent($0) }
    if phase == .evening, !left.isEmpty, !appState.isAttentionSnoozed("still-open", now: now) {
      add("still-open", .waiting, left.count == 1 ? "1 task is still open" : "\(left.count) tasks are still open", nil,
          Choice(title: left.count == 1 ? "Move it to tomorrow" : "Move all to tomorrow") {
            Task {
              await appState.undoable(left.count == 1 ? "Moved to tomorrow" : "Moved \(left.count) tasks to tomorrow", left.map { .task($0.id) }) {
                for task in left { await appState.scheduleTask(id: task.id, on: Snooze.tomorrow()) }
              }
            }
          }, later("still-open"))
    }
    for slipping in appState.slippingTasks(now: now) {
      add("slip-\(slipping.id)", .slipping, "\(slipping.task.title) keeps moving", "Moved \(slipping.moves) times since \(slipping.since.formatted(.dateTime.day().month(.abbreviated))).",
          Choice(title: "Book 45 min") { Task { await appState.bookSlippingFocus(slipping) } },
          Choice(title: "Split it") { appState.splitSlippingTask(slipping); desk.show(.task(slipping.task.id)); desk.focus = .step(slipping.task.id) },
          Choice(title: "Drop it") { Task { await appState.dropSlippingTask(slipping) } })
    }
    for catchUp in appState.catchUps(now: now) {
      add("catch-\(catchUp.id)", .slipping, "\(catchUp.title) could use half an hour", catchUp.reason,
          Choice(title: "Book 30 min tonight") { Task { await appState.bookCatchUp(catchUp) } }, Choice(title: "Not now") { appState.skipCatchUp(catchUp) })
    }
    let proposals = appState.focusProposals(now: now)
    if !proposals.isEmpty {
      add("proposals", .offer, proposals.count == 1 ? "A focus block fits today" : "\(proposals.count) focus blocks fit today", proposals.map { "\($0.title), \(DayPlanText.range($0.start, $0.end))" }.joined(separator: "\n"),
          Choice(title: DayPlanText.bookAll(proposals.count)) { Task { await appState.bookFocus(proposals) } }, Choice(title: "Not today") { appState.dismissDayPlan() })
    } else if appState.dayPlanRequestedDay == RoutineDay.key(for: Calendar.current.startOfDay(for: now)) {
      add("no-room", .offer, "No room for another focus block today", "Nothing fits before \(appState.dayHours.end.text()), or nothing is left to focus on.", Choice(title: "All right") { appState.dismissDayPlan() })
    }
    for suggestion in appState.pendingSuggestions {
      add("ask-\(suggestion.id)", .offer, suggestion.title, "From \(suggestion.source == .slack ? "Slack" : "GitHub"), \(suggestion.place.components(separatedBy: " · ").first ?? suggestion.place)",
          Choice(title: "Add") { Task { await appState.acceptSuggestion(suggestion) } }, Choice(title: "Leave it out") { Task { await appState.dismissSuggestion(suggestion) } })
    }
    if phase == .morning, !appState.isAttentionSnoozed("set-up", now: now) {
      add("set-up", .ready, "Set up the day", "Serenity can look for room to focus on what matters.", Choice(title: "Plan my day") { appState.planMyDay(now: now) }, later("set-up"))
    }
    return PhoneTodayExtras.sorted(items) { $0.urgency }
  }

  /// "6 done, 1h 50m in focus, 2 of 3 routines."
  private static func figures(_ appState: AppState, _ now: Date) -> String { dayInFigures(appState, now) + ". Settle what is open and pick tomorrow's three." }

  static func dayInFigures(_ appState: AppState, _ now: Date) -> String {
    let day = PhoneDaySnapshot.make(tasks: appState.tasks, focusBlocks: appState.focusBlocks, routines: appState.routineSummaries(now: now), now: now)
    return ["\(day.tasksDone) done", day.focusMinutes > 0 ? "\(DeskClock.length(Double(day.focusMinutes))) in focus" : nil, day.routinesDue > 0 ? "\(day.routinesDone) of \(day.routinesDue) routines" : nil]
      .compactMap { $0 }.joined(separator: ", ")
  }
}

/// One line under the tiles, the most urgent first. It opens in place.
struct DeskQuietLine: View {
  let items: [DeskQuietItem]
  @Binding var isOpen: Bool
  @Environment(\.accessibilityReduceMotion) private var reduceMotion
  @State private var isOver = false

  var body: some View {
    VStack(alignment: .leading, spacing: 0) {
      Button { withAnimation(SerenityLook.Motion.calm(SerenityLook.Motion.ease(0.32), reduceMotion)) { isOpen.toggle() } } label: {
        HStack(spacing: 13) {
          Circle().fill(DeskLook.accent).frame(width: 6, height: 6).frame(width: 18)
          Text(verbatim: isOpen && items.count > 1 ? "\(items.count) things to look at" : items.first?.title ?? "").look(DeskText.body)
            .foregroundStyle(isOver || isOpen ? DeskLook.ink : DeskLook.mid).lineLimit(1)
          if items.count > 1, !isOpen { Text("and \(items.count - 1) more").look(DeskText.detail).foregroundStyle(DeskLook.dim).fixedSize() }
          Spacer(minLength: 0)
          SerenityIconView(.down, size: 16).foregroundStyle(DeskLook.dim).rotationEffect(.degrees(isOpen ? 0 : -90))
        }
        .padding(.horizontal, 14)
        .frame(height: 36)
        .contentShape(Rectangle())
      }
      .buttonStyle(.plain)
      .deskHover($isOver)
      .accessibilityLabel("\(items.first?.title ?? "")\(items.count > 1 ? ", and \(items.count - 1) more" : "")")
      .accessibilityValue(isOpen ? "Open" : "Closed")
      if isOpen {
        VStack(alignment: .leading, spacing: 0) { ForEach(items) { item in row(item) } }
          .padding(EdgeInsets(top: 0, leading: 45, bottom: 8, trailing: 14))
          .transition(.opacity)
      }
    }
    .background(isOpen ? DeskLook.raised : isOver ? DeskLook.hover : .clear, in: RoundedRectangle(cornerRadius: 10, style: .continuous))
  }

  private func row(_ item: DeskQuietItem) -> some View {
    HStack(alignment: .top, spacing: 16) {
      VStack(alignment: .leading, spacing: 2) {
        if items.count > 1 { Text(verbatim: item.title).look(DeskText.row).foregroundStyle(DeskLook.ink) }
        if let reason = item.reason { Text(verbatim: reason).look(DeskText.detail).lineSpacing(2).foregroundStyle(DeskLook.dim) }
      }
      .fixedSize(horizontal: false, vertical: true)
      .padding(.vertical, 6)
      .frame(maxWidth: .infinity, alignment: .leading)
      HStack(spacing: 2) {
        ForEach(Array(item.choices.enumerated()), id: \.element.id) { i, choice in
          Button(choice.title, action: choice.run).buttonStyle(DeskQuietStyle(look: i == 0 ? .filled : .plain, height: 28, padding: 10, text: DeskText.detail))
        }
      }
      .fixedSize()
      .padding(.vertical, 4)
    }
    .frame(minHeight: 36)
  }
}
