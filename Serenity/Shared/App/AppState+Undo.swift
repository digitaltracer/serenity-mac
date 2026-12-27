import Foundation

/// Something a change can touch, and Undo can put back.
enum UndoSubject: Hashable {
  case task(String)
  case goal(String)
  case routine(String)
  case entry(String)
  case project(String)
}

extension AppState {
  /// A thing exactly as it was before a change; the value is nil when it did not exist.
  private enum Before: Equatable {
    case task(String, TaskEntity?)
    case goal(String, GoalEntity?)
    /// With its ticks and workouts, since deleting a routine takes those too.
    case routine(String, RoutineEntity?, [RoutineCheckEntity], [WorkoutEntity])
    case entry(String, JournalEntryEntity?)
    case project(String, ProjectEntity?)
  }

  /// What saving these items can touch.
  func undoSubjects(of items: [VoiceCaptureItem]) -> [UndoSubject] {
    items.filter(\.include).compactMap { item in
      switch item.kind {
      case .task: .task(item.id)
      case .journal: .entry(item.id)
      case .goalCheckIn: item.goalId.map { .goal($0) }
      case .routineDone: item.routineId.map { .routine($0) }
      case .taskDone: item.taskId.map { .task($0) }
      }
    }
  }

  /// Makes a change and offers to take it back whole. Says nothing when nothing changed.
  func undoable(_ message: String, _ subjects: [UndoSubject], change: () async -> Void) async {
    let before = subjects.map(state(of:)), known = Set(tasks.map(\.id)), started = Date()
    await change()
    guard subjects.map(state(of:)) != before else { return }
    // One message, the one with Undo.
    activeToast = nil

    let repeating = before.compactMap { item -> TaskEntity? in
      if case .task(_, let task?) = item, task.recurring != nil { return task }
      return nil
    }
    // Ticking a repeating task makes its next one, which has to go again.
    let made = tasks.filter { task in
      !known.contains(task.id) && task.createdAt >= started && repeating.contains { $0.title == task.title && $0.recurring == task.recurring }
    }
    offerUndo(message) { [weak self] in
      await self?.putBack(before + made.map { .task($0.id, nil) })
    }
  }

  private func state(of subject: UndoSubject) -> Before {
    switch subject {
    case .task(let id): .task(id, tasks.first { $0.id == id })
    case .goal(let id): .goal(id, goals.first { $0.id == id })
    case .routine(let id): .routine(id, routines.first { $0.id == id }, routineChecks.filter { $0.routineId == id }, workouts.filter { $0.routineId == id })
    case .entry(let id): .entry(id, journalEntries.first { $0.id == id })
    case .project(let id): .project(id, projects.first { $0.id == id })
    }
  }

  /// Each write gets a new `updatedAt`, because iCloud keeps the newer of two versions.
  private func putBack(_ items: [Before]) async {
    let now = Date(), profile = settings.backendProfile
    do {
      for item in items {
        switch item {
        case .task(let id, let old):
          let exists = tasks.contains { $0.id == id }
          if var old {
            old.updatedAt = now
            if exists { try await saveTask(old, recordsHistory: false) } else { try await createTask(old) }
          } else if exists {
            try await deleteTask(id: id, in: profile)
            selectedTaskIDs.remove(id)
          }
        case .goal(let id, let old):
          let exists = goals.contains { $0.id == id }
          if var old {
            old.updatedAt = now
            if exists { try await saveGoal(old) } else { try await createGoal(old) }
          } else if exists {
            try await deleteGoal(id: id, in: profile)
          }
        case .entry(let id, let old):
          let exists = journalEntries.contains { $0.id == id }
          if var old {
            old.updatedAt = now
            if exists { try await saveJournalEntry(old) } else { try await createJournalEntry(old) }
          } else if exists {
            try await deleteJournalEntry(id: id, in: profile)
          }
        case .project(let id, let old):
          let exists = projects.contains { $0.id == id }
          if var old {
            old.updatedAt = now
            if exists { try await saveProject(old) } else { try await createProject(old) }
          } else if exists {
            try await deleteProject(id: id, in: profile)
          }
        case .routine(let id, let old, let checks, let done):
          await putBackRoutine(id: id, old, checks: checks, workouts: done, now: now)
        }
      }
      await refreshCoreWorkflowData()
    } catch {
      showError(title: "Failed to undo", message: error.localizedDescription)
    }
  }

  private func putBackRoutine(id: String, _ old: RoutineEntity?, checks: [RoutineCheckEntity], workouts done: [WorkoutEntity], now: Date) async {
    guard var old else { return await deleteRoutine(id: id) }
    let current = routines.first { $0.id == id }, currentChecks = routineChecks.filter { $0.routineId == id }, currentDone = workouts.filter { $0.routineId == id }
    await mutateLocalData(failureTitle: "Failed to undo") { repositories in
      if current != old {
        old.updatedAt = now
        try repositories.routines.save(old)
      }
      for check in currentChecks where !checks.contains(where: { $0.id == check.id }) { try repositories.routineChecks.delete(id: check.id) }
      for var check in checks where !currentChecks.contains(check) {
        check.updatedAt = now
        try repositories.routineChecks.save(check)
      }
      for workout in currentDone where !done.contains(where: { $0.id == workout.id }) { try repositories.workouts.delete(id: workout.id) }
      for var workout in done where !currentDone.contains(workout) {
        workout.updatedAt = now
        try repositories.workouts.save(workout)
      }
    }
  }
}
