import Foundation

enum PhoneWidgetSnapshotBuilder {
  static let goalLimit = 4

  static func make(
    tasks: [TaskEntity],
    focusBlocksToday: [FocusBlockEntity],
    activeFocus: FocusBlockEntity?,
    focusCaption: String?,
    routines: [RoutineSummary],
    reports: [GoalReport],
    inboxCount: Int,
    day: PhoneWidgetSnapshot.Day? = nil,
    theme: String? = nil,
    now: Date = Date(),
    calendar: Calendar = .current
  ) -> PhoneWidgetSnapshot {
    let plan = TodayBriefing.planItems(tasks: tasks, focusBlocks: focusBlocksToday, day: now, now: now, calendar: calendar)
    let nextUp = PhoneNextUp.make(timed: plan.timed, untimed: plan.untimed, now: now)

    let goals = reports
      .filter { $0.goal.status == .active && $0.kind != .area && !$0.needsSetup }
      .sorted { lhs, rhs in
        if lhs.needsAttention != rhs.needsAttention { return lhs.needsAttention }
        return lhs.fraction > rhs.fraction
      }
      .prefix(goalLimit)
      .map(goal)

    var attention: [String] = []
    if inboxCount > 0 { attention.append(inboxCount == 1 ? "1 task needs a day" : "\(inboxCount) tasks need a day") }
    if let behind = reports.first(where: { $0.needsAttention && $0.kind != .area }) {
      attention.append("\(behind.goal.title) is \(behind.statusLabel)")
    }

    return PhoneWidgetSnapshot(
      generatedAt: now,
      dayKey: RoutineDay.key(for: RoutineDay.current(now: now, calendar: calendar), calendar: calendar),
      nextUp: nextUp.rows.map { PhoneWidgetSnapshot.PlanRow(id: $0.id, title: $0.item.title, start: $0.item.start, isFocus: $0.item.kind == .focus) },
      laterCount: nextUp.later?.count ?? 0,
      inboxCount: inboxCount,
      attentionLine: attention.isEmpty ? nil : attention.joined(separator: ". "),
      routines: routines.filter(\.isScheduledToday).map {
        PhoneWidgetSnapshot.Routine(id: $0.routine.id, title: $0.routine.title, done: $0.today == .done)
      },
      goals: Array(goals),
      focus: activeFocus.map { focus($0, caption: focusCaption, now: now) },
      day: day,
      theme: theme
    )
  }

  static func day(_ shape: DayShape, now: Date, calendar: Calendar = .current) -> PhoneWidgetSnapshot.Day {
    let zero = calendar.startOfDay(for: now)
    func at(_ hour: Double) -> Date { calendar.date(byAdding: .minute, value: Int((hour * 60).rounded()), to: zero) ?? zero }
    let hours = stride(from: DayShape.firstHour, through: DayShape.lastHour, by: 0.5)
    return PhoneWidgetSnapshot.Day(
      hill: hours.map { (shape.height(at: $0) * 100).rounded() / 100 },
      opens: at(DayShape.firstHour),
      closes: at(DayShape.lastHour),
      slots: shape.entries.filter { !$0.isDone && !$0.isBooked && !$0.isRoughly && !$0.isAllDay }.compactMap { entry in
        entry.hour.map { PhoneWidgetSnapshot.Day.Slot(title: entry.title, start: at($0), end: at($0 + entry.minutes / 60)) }
      }.sorted { ($0.start, $0.end) < ($1.start, $1.end) }
    )
  }

  static func goal(_ report: GoalReport) -> PhoneWidgetSnapshot.Goal {
    var quick: Double?
    if report.isManual {
      let presets = report.logPresets
      quick = report.logsByOne ? 1 : (presets.count > 1 ? presets[1] : presets.first)
    }
    let isBehind: Bool
    if case .behind = report.pace { isBehind = true } else { isBehind = false }
    return PhoneWidgetSnapshot.Goal(
      id: report.goal.id,
      title: report.goal.title,
      current: report.current,
      target: report.target,
      unit: report.unit,
      status: report.statusLabel,
      isBehind: isBehind,
      expectedFraction: report.isPaused ? nil : report.expectedFraction,
      quickAmount: quick,
      quickLabel: quick.map { "+\(report.amountPhrase($0))" }
    )
  }

  static func focus(_ block: FocusBlockEntity, caption: String?, now: Date) -> PhoneWidgetSnapshot.Focus {
    let paused = block.status == .paused
    let active = block.activeSeconds(at: now)
    let planned = FocusBlockTiming.plannedSeconds(for: block)
    if block.isOpenEnded {
      return PhoneWidgetSnapshot.Focus(
        id: block.id, title: block.title, caption: caption ?? "", isPaused: paused, isOpenEnded: true,
        endsAt: nil, effectiveStart: now.addingTimeInterval(-active),
        frozenSeconds: paused ? active : nil, plannedSeconds: planned
      )
    }
    let remaining = planned - active
    return PhoneWidgetSnapshot.Focus(
      id: block.id, title: block.title, caption: caption ?? "", isPaused: paused, isOpenEnded: false,
      endsAt: paused ? nil : now.addingTimeInterval(remaining),
      effectiveStart: now.addingTimeInterval(remaining - planned),
      frozenSeconds: paused ? remaining : nil, plannedSeconds: planned
    )
  }
}
