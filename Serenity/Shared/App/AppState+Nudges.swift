import Foundation
import UserNotifications
#if canImport(AppKit)
import AppKit
#endif

extension AppState {
  static let nudgeLaterKey = "serenity.nudges.later"

  var nudgeLaterReminders: [String: Date] {
    let raw = UserDefaults.standard.dictionary(forKey: Self.nudgeLaterKey) as? [String: Double] ?? [:]
    return raw.mapValues { Date(timeIntervalSince1970: $0) }
  }

  private func saveNudgeLaterReminders(_ reminders: [String: Date]) {
    let kept = NudgePlan.pruned(reminders, now: Date())
    UserDefaults.standard.set(kept.mapValues(\.timeIntervalSince1970), forKey: Self.nudgeLaterKey)
  }

  func nudgeContext(now: Date = Date()) -> NudgePlan.Context {
    NudgePlan.Context(
      now: now,
      preferences: nudgePreferences,
      tasks: tasks,
      routines: routines,
      routineChecks: routineChecks,
      journalEntries: journalEntries,
      focusBlocks: focusBlocks,
      lastShutdownDay: lastShutdownDay,
      planDismissedDay: dayPlanDismissedDay,
      standupRecall: standups.max { $0.generatedAt < $1.generatedAt }?.recall,
      laterReminders: nudgeLaterReminders,
      dayHours: dayHours
    )
  }

  /// Everything this device should have queued besides task and review reminders.
  func plannedNudges(now: Date = Date()) -> [NotifiableOccurrence] {
    let context = nudgeContext(now: now)
    var nudges = showNudgesOnThisDevice && coreWorkflowState == .ready ? NudgePlan.occurrences(context) : []
    if showNudgesOnThisDevice, coreWorkflowState == .ready,
       let suggested = NudgePlan.suggestionNudge(pending: pendingSuggestions, firstSeen: suggestionFirstSeen(now: now), context) {
      nudges.append(suggested)
    }
    if showNudgesOnThisDevice, coreWorkflowState == .ready, nudgePreferences.slipping {
      let slipping = slippingTasks(now: now)
      if let nudge = NudgePlan.slippingNudge(slipping, firstSeen: slippingFirstSeen(slipping, now: now), context) {
        nudges.append(nudge)
      }
    }
    return nudges + NudgePlan.laterOccurrences(context)
  }

  // MARK: Settings

  func setNudgePreferences(_ preferences: NudgePreferences) {
    guard preferences != nudgePreferences else { return }
    let suggestionsChanged = preferences.suggestedTasks != nudgePreferences.suggestedTasks
    nudgePreferences = preferences
    if suggestionsChanged {
      restartSuggestionPolling()
      rebuildSuggestions()
    }
    SettingsSyncCoordinator.shared.setSyncable(preferences.encoded, forKey: NudgePreferences.defaultsKey)
    Task {
      await requestNudgePermissionIfNeeded()
      syncTaskNotifications()
    }
  }

  func setShowNudgesOnThisDevice(_ show: Bool) {
    showNudgesOnThisDevice = show
    UserDefaults.standard.set(show, forKey: NudgePreferences.showOnThisDeviceKey)
    Task {
      await requestNudgePermissionIfNeeded()
      syncTaskNotifications()
    }
  }

  func setDayHours(_ hours: DayHours) {
    guard hours != dayHours else { return }
    dayHours = hours
    SettingsSyncCoordinator.shared.setSyncable(hours.encoded, forKey: DayHours.defaultsKey)
    syncTaskNotifications()
  }

  func reloadDayHours() {
    dayHours = DayHours.decode(UserDefaults.standard.string(forKey: DayHours.defaultsKey))
    syncTaskNotifications()
  }

  func reloadNudgePreferences() {
    nudgePreferences = NudgePreferences.decode(UserDefaults.standard.string(forKey: NudgePreferences.defaultsKey))
    syncTaskNotifications()
  }

  /// Asks the system once; after that only Settings can change the answer.
  func requestNudgePermissionIfNeeded() async {
    let center = SystemNotificationCenter()
    guard center.isAvailable, showNudgesOnThisDevice, nudgePreferences.anyEnabled else { return }
    notificationsDenied = !(await center.authorizationGranted())
  }

  // MARK: Responding to a notification

  func handleNotificationResponse(action: String, info: [String: String]) async {
    let kind = info[NudgePlan.Info.kind].flatMap(NudgePlan.Kind.init(rawValue:))
    switch action {
    case UNNotificationDefaultActionIdentifier:
      openNudge(kind: kind, info: info)
    case NudgePlan.Action.write:
      openJournalComposer()
    case UNNotificationDismissActionIdentifier, NudgePlan.Action.notTonight, NudgePlan.Action.notNow, NudgePlan.Action.nothing:
      return
    case NudgePlan.Action.open:
      await prepareForBackgroundWork()
      openStandupFromNudge()
    case NudgePlan.Action.sayIt:
      await prepareForBackgroundWork()
      startMeetingFollowUp(taskID: info[NudgePlan.Info.target] ?? "")
    case NudgePlan.Action.start:
      await prepareForBackgroundWork()
      setSection(.home)
      await startFocusBlock(id: info[NudgePlan.Info.target] ?? "")
      activateForNudge()
    default:
      await prepareForBackgroundWork()
      await performNudgeAction(action, kind: kind, info: info)
      await syncICloudAndWait()
    }
  }

  func openJournalComposer() {
    setSection(.journal)
    journalComposeRequested = true
    activateForNudge()
  }

  private func openNudge(kind: NudgePlan.Kind?, info: [String: String]) {
    switch kind {
    case .shutdown:
      setSection(.home)
      isShutdownPresented = true
    case .journal:
      openJournalComposer()
      return
    case .routine:
      focusedRoutineID = info[NudgePlan.Info.target]
      setSection(.routines)
    case .followUp:
      startMeetingFollowUp(taskID: info[NudgePlan.Info.target] ?? "")
      return
    case .standup:
      openStandupFromNudge()
      return
    default:
      setSection(.home)
    }
    activateForNudge()
  }

  private func openStandupFromNudge() {
    setSection(.standup)
    if standupBoard == nil {
      Task { await buildStandupBoard() }
    }
    activateForNudge()
  }

  /// Opens voice capture for one meeting; what is saved is tagged with it.
  func startMeetingFollowUp(taskID: String) {
    setSection(.home)
    guard let task = tasks.first(where: { $0.id == taskID }), let meeting = MeetingFollowUp(task) else { return }
    meetingFollowUp = meeting
    #if os(iOS)
    phoneDeepLink = URL(string: "serenity://capture?voice=1")
    #else
    isVoiceCapturePresented = true
    #endif
    activateForNudge()
  }

  private func activateForNudge() {
    #if os(macOS)
    NSApp.activate(ignoringOtherApps: true)
    #endif
  }

  /// A button pressed with the app in the background can arrive before anything has loaded.
  func prepareForBackgroundWork() async {
    if case .idle = databaseBootstrapState {
      await loadBackendSelectionState()
      await bootstrapLocalDatabaseIfNeeded()
    }
    if coreWorkflowState != .ready {
      await refreshCoreWorkflowData()
    }
  }

  private func performNudgeAction(_ action: String, kind: NudgePlan.Kind?, info: [String: String], now: Date = Date()) async {
    let target = info[NudgePlan.Info.target] ?? ""
    switch (kind, action) {
    case (.task, NudgePlan.Action.done):
      if tasks.contains(where: { $0.id == target && !$0.completed }) {
        await toggleTaskCompletion(id: target)
      }
    case (.task, NudgePlan.Action.tomorrow):
      await scheduleTask(id: target, on: Snooze.tomorrow(after: now))
    case (.task, NudgePlan.Action.snooze):
      var reminders = nudgeLaterReminders
      reminders[NudgePlan.laterKey(taskID: target)] = now.addingTimeInterval(NudgePlan.laterInterval)
      saveNudgeLaterReminders(reminders)
      syncTaskNotifications()
    case (.routine, NudgePlan.Action.done):
      await markRoutineFromNudge(routineID: target, day: info[NudgePlan.Info.day], status: .done, now: now)
    case (.routine, NudgePlan.Action.skip):
      await markRoutineFromNudge(routineID: target, day: info[NudgePlan.Info.day], status: .skipped, now: now)
    case (.standup, NudgePlan.Action.later):
      var reminders = nudgeLaterReminders
      reminders[NudgePlan.laterKey(standupDay: info[NudgePlan.Info.day] ?? "")] = now.addingTimeInterval(10 * 60)
      saveNudgeLaterReminders(reminders)
      syncTaskNotifications()
    case (.routine, NudgePlan.Action.later):
      var reminders = nudgeLaterReminders
      reminders[NudgePlan.laterKey(routineID: target, day: info[NudgePlan.Info.day] ?? "")] = now.addingTimeInterval(NudgePlan.laterInterval)
      saveNudgeLaterReminders(reminders)
      syncTaskNotifications()
    case (.shutdown, NudgePlan.Action.moveAll):
      let ids = (info[NudgePlan.Info.targets] ?? "").split(separator: ",").map(String.init)
      await moveTasksToTomorrow(ids: ids, now: now)
    case (.undoMove, NudgePlan.Action.undo):
      await restoreDueDates(info[NudgePlan.Info.restore])
    case (.plan, NudgePlan.Action.book):
      let ids = await bookFocus(NudgePlan.decodeProposals(info[NudgePlan.Info.targets]), now: now)
      guard !ids.isEmpty else { return }
      await SystemNotificationCenter().postNow(NotifiableOccurrence(
        id: "undo:\(UUID().uuidString)",
        fireDate: now,
        title: ids.count == 1 ? "Booked 1 focus block" : "Booked \(ids.count) focus blocks",
        body: "Undo takes them off today's plan.",
        category: NudgePlan.Category.undo,
        userInfo: [NudgePlan.Info.kind: NudgePlan.Kind.undoBook.rawValue, NudgePlan.Info.restore: ids.joined(separator: ",")]
      ))
    case (.undoBook, NudgePlan.Action.undo):
      await removeFocusBlocks(ids: (info[NudgePlan.Info.restore] ?? "").split(separator: ",").map(String.init))
    default:
      break
    }
  }

  /// Only today's mark can change, and a nudge from an earlier day is ignored rather than toggled.
  private func markRoutineFromNudge(routineID: String, day: String?, status: RoutineCheckStatus, now: Date) async {
    let today = RoutineDay.key(for: RoutineDay.current(now: now))
    guard day == today else { return }
    let current = routineChecks.first { $0.routineId == routineID && $0.day == today }?.status
    guard current != status else { return }
    switch status {
    case .done: await toggleRoutineDone(id: routineID, now: now)
    case .skipped: await toggleRoutineSkip(id: routineID, now: now)
    }
  }

  /// Moves what is still open from the shutdown nudge, then offers Undo as a notification of its own.
  func moveTasksToTomorrow(ids: [String], now: Date = Date()) async {
    let tomorrow = Snooze.tomorrow(after: now)
    let movable = tasks.filter { task in
      guard ids.contains(task.id), !task.completed, let due = task.dueDate else { return false }
      return due < tomorrow
    }
    guard !movable.isEmpty else { return }
    let previous = Dictionary(uniqueKeysWithValues: movable.map { ($0.id, $0.dueDate?.timeIntervalSince1970 ?? 0) })
    for task in movable {
      await scheduleTask(id: task.id, on: tomorrow)
    }

    let message = movable.count == 1 ? "Moved “\(movable[0].title)” to tomorrow" : "Moved \(movable.count) tasks to tomorrow"
    let restore = (try? JSONEncoder().encode(previous)).flatMap { String(data: $0, encoding: .utf8) } ?? "{}"
    offerUndo(message) { [weak self] in
      await self?.restoreDueDates(restore)
    }
    await SystemNotificationCenter().postNow(NotifiableOccurrence(
      id: "undo:\(UUID().uuidString)",
      fireDate: now,
      title: message,
      body: "Undo puts them back on today.",
      category: NudgePlan.Category.undo,
      userInfo: [NudgePlan.Info.kind: NudgePlan.Kind.undoMove.rawValue, NudgePlan.Info.restore: restore]
    ))
  }

  private func restoreDueDates(_ encoded: String?) async {
    guard let data = encoded?.data(using: .utf8),
          let previous = try? JSONDecoder().decode([String: Double].self, from: data)
    else { return }
    for (id, stamp) in previous {
      await adjustTask(id: id) { $0.dueDate = stamp > 0 ? Date(timeIntervalSince1970: stamp) : nil }
    }
  }
}
