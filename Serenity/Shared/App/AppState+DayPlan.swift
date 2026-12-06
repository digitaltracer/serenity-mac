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
      topThreeIDs: topThreeTasks(on: now).map(\.id)
    )
  }

  func focusMoves(now: Date = Date()) -> [FocusMove] {
    let kept = UserDefaults.standard.dictionary(forKey: Self.keptMovesKey) as? [String: String] ?? [:]
    return DayPlanner.moves(on: now, now: now, tasks: tasks, focusBlocks: focusBlocks)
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
    await mutateLocalData(failureTitle: "Failed to book focus") { repositories in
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
    await mutateLocalData(failureTitle: "Failed to move focus block") { repositories in
      try repositories.focusBlocks.save(block)
    }
  }
}
