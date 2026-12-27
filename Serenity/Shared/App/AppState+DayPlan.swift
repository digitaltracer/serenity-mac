import Foundation

extension AppState {
  static let dayPlanDismissedKey = "serenity.plan.dismissedDay"
  private static let keptMovesKey = "serenity.plan.keptMoves"

  private func dayKey(_ date: Date) -> String {
    RoutineDay.key(for: Calendar.current.startOfDay(for: date))
  }

  /// Shown when the nudge is on and today wasn't dismissed, or when asked for by hand.
  func showsDayPlan(now: Date = Date()) -> Bool {
    let key = dayKey(now)
    return dayPlanRequestedDay == key || (nudgePreferences.planDay.enabled && dayPlanDismissedDay != key)
  }

  func focusProposals(now: Date = Date()) -> [FocusProposal] {
    guard showsDayPlan(now: now) else { return [] }
    return DayPlanner.proposals(
      on: now, now: now, tasks: tasks, focusBlocks: focusBlocks,
      topThreeIDs: topThreeTasks(on: now).map(\.id), hours: dayHours
    )
  }

  func focusMoves(now: Date = Date()) -> [FocusMove] {
    let kept = UserDefaults.standard.dictionary(forKey: Self.keptMovesKey) as? [String: String] ?? [:]
    return DayPlanner.moves(on: now, now: now, tasks: tasks, focusBlocks: focusBlocks, hours: dayHours)
      .filter { kept[$0.blockId] != Self.slotKey($0.from) }
  }

  private static func slotKey(_ interval: DateInterval) -> String {
    "\(Int(interval.start.timeIntervalSince1970))-\(Int(interval.end.timeIntervalSince1970))"
  }

  func planMyDay(now: Date = Date()) {
    let key = dayKey(now)
    dayPlanRequestedDay = key
    if dayPlanDismissedDay == key {
      dayPlanDismissedDay = nil
      SettingsSyncCoordinator.shared.removeSyncable(forKey: Self.dayPlanDismissedKey)
    }
  }

  func dismissDayPlan(now: Date = Date()) {
    let key = dayKey(now)
    dayPlanRequestedDay = nil
    dayPlanDismissedDay = key
    SettingsSyncCoordinator.shared.setSyncable(key, forKey: Self.dayPlanDismissedKey)
    syncTaskNotifications()
  }

  /// Books the proposals as planned focus blocks linked to their tasks, with Undo.
  @discardableResult
  func bookFocus(_ slots: [(taskId: String, interval: DateInterval)], now: Date = Date()) async -> [String] {
    let blocks = slots.compactMap { slot -> FocusBlockEntity? in
      guard let task = tasks.first(where: { $0.id == slot.taskId }) else { return nil }
      return FocusBlockEntity(
        id: UUID().uuidString,
        title: Self.focusTitle(task.title),
        start: slot.interval.start,
        end: slot.interval.end,
        goalId: nil,
        taskIds: [task.id],
        status: .planned,
        startedAt: nil,
        finishedAt: nil,
        loggedMinutes: 0,
        createdAt: now,
        updatedAt: now
      )
    }
    guard !blocks.isEmpty else { return [] }
    await mutateLocalData(failureTitle: "The focus time could not be booked") { repositories in
      for block in blocks { try repositories.focusBlocks.save(block) }
    }
    let ids = blocks.map(\.id)
    offerUndo(blocks.count == 1 ? "Booked focus for \(blocks[0].title)" : "Booked \(blocks.count) focus blocks") { [weak self] in
      await self?.removeFocusBlocks(ids: ids)
    }
    return ids
  }

  func bookFocus(_ proposals: [FocusProposal]) async {
    await bookFocus(proposals.map { ($0.taskId, DateInterval(start: $0.start, end: $0.end)) })
  }

  func applyFocusMove(_ move: FocusMove) async {
    await setFocusBlockTimes(id: move.blockId, to: move.to)
    offerUndo("Moved \(move.title)") { [weak self] in
      await self?.setFocusBlockTimes(id: move.blockId, to: move.from)
    }
  }

  func keepFocusBlock(_ move: FocusMove) {
    var kept = UserDefaults.standard.dictionary(forKey: Self.keptMovesKey) as? [String: String] ?? [:]
    kept[move.blockId] = Self.slotKey(move.from)
    UserDefaults.standard.set(kept, forKey: Self.keptMovesKey)
    objectWillChange.send()
  }

  private func setFocusBlockTimes(id: String, to interval: DateInterval) async {
    guard var block = focusBlocks.first(where: { $0.id == id }), block.status == .planned else { return }
    block.start = interval.start
    block.end = interval.end
    block.updatedAt = Date()
    await mutateLocalData(failureTitle: "The focus time could not be moved") { repositories in
      try repositories.focusBlocks.save(block)
    }
  }
}

// MARK: - Slipping

extension AppState {
  private static let slippingFirstSeenKey = "serenity.slipping.firstSeen"

  /// Tasks that keep moving, unless already given a focus block or put off for now.
  func slippingTasks(now: Date = Date()) -> [SlippingTask] {
    guard nudgePreferences.slipping else { return [] }
    let focused = Set(focusBlocks.filter { $0.status != .done && $0.end > now }.flatMap(\.taskIds))
    return Slipping.tasks(tasks).filter { !focused.contains($0.id) && !isAttentionSnoozed("slipping-\($0.id)", now: now) }
  }

  func catchUps(now: Date = Date()) -> [CatchUp] {
    guard nudgePreferences.slipping else { return [] }
    return Slipping.catchUps(reports: goalReports(now: now), now: now, tasks: tasks, focusBlocks: focusBlocks)
      .filter { !isAttentionSnoozed("catch-up-\($0.goalId)", now: now) }
  }

  /// Opens the task to break it up, and rests its card for a week.
  func splitSlippingTask(_ item: SlippingTask, now: Date = Date()) {
    hideAttention(id: "slipping-\(item.id)", until: now.addingTimeInterval(7 * 86_400), now: now)
  }

  /// Books 45 minutes in the next free slot today, or tomorrow if today is full.
  func bookSlippingFocus(_ item: SlippingTask, now: Date = Date()) async {
    let calendar = Calendar.current
    for offset in 0..<2 {
      guard let day = calendar.date(byAdding: .day, value: offset, to: calendar.startOfDay(for: now)),
            let window = DayPlanner.window(on: day, now: now, hours: dayHours)
      else { continue }
      let busy = DayPlanner.busy(on: day, tasks: tasks, focusBlocks: focusBlocks)
      if let slot = DayPlanner.slots(busy: busy, window: window, limit: 1).first {
        await bookFocus([(item.task.id, DateInterval(start: slot.0.start, duration: DayPlanner.minimumMinutes * 60))])
        return
      }
    }
    showToast("No free 45 minutes today or tomorrow between \(dayHours.start.text()) and \(dayHours.end.text())")
  }

  func dropSlippingTask(_ item: SlippingTask) async {
    let task = item.task
    await deleteTask(id: task.id)
    offerUndo("Dropped “\(task.title)”") { [weak self] in
      await self?.restoreTask(task)
    }
  }

  func bookCatchUp(_ catchUp: CatchUp) async {
    let id = UUID().uuidString
    await planFocusBlock(title: catchUp.title, start: catchUp.start, minutes: Int(Slipping.catchUpMinutes), goalId: catchUp.goalId, id: id)
    offerUndo("Booked 30 min for \(catchUp.title)") { [weak self] in
      await self?.removeFocusBlocks(ids: [id])
    }
  }

  func skipCatchUp(_ catchUp: CatchUp, now: Date = Date()) {
    snoozeAttention(id: "catch-up-\(catchUp.goalId)", until: WeeklyReview.nextMonday(after: now), now: now)
  }

  func slippingFirstSeen(_ items: [SlippingTask], now: Date = Date()) -> [String: Date] {
    var seen = UserDefaults.standard.dictionary(forKey: Self.slippingFirstSeenKey) as? [String: Double] ?? [:]
    for item in items where seen[item.id] == nil {
      seen[item.id] = now.timeIntervalSince1970
    }
    let live = Set(items.map(\.id))
    seen = seen.filter { live.contains($0.key) }
    UserDefaults.standard.set(seen, forKey: Self.slippingFirstSeenKey)
    return seen.mapValues { Date(timeIntervalSince1970: $0) }
  }
}
