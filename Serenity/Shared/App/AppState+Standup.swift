import Foundation

/// The stand-up as both devices show it: words that are always there, and what can be done to them.
extension AppState {
  /// The next stand-up in the calendar.
  func nextStandup(now: Date = Date()) -> Date? { NudgePlan.nextStandup(after: now, nudgeContext(now: now)) }

  /// Gathers the list again, unless the person has already worked on today's.
  func prepareStandup(now: Date = Date()) async {
    let isToday = standupBoard.map { Calendar.current.isDate($0.window.end, inSameDayAs: now) } ?? false
    guard !isToday || (standupScript == nil && !standupBoardEdited) else { return }
    await buildStandupBoard(now: now)
  }

  /// Forgets what was moved, added and rewritten, and gathers the list afresh.
  func startStandupOver(now: Date = Date()) async {
    let was = (standupBoard, standupBoardEdited), hadWords = standupScript != nil
    rewriteStandup {} undo: {}
    await buildStandupBoard(now: now)
    guard !hadWords else { return }
    offerUndo("Back to how it was put together") { [weak self] in
      guard let self else { return }
      (standupBoard, standupBoardEdited) = was
    }
  }

  /// What is said: the words written or kept, or else the ones put together from the list.
  func standupWords(now: Date = Date()) -> StandupScript? { standupScript ?? standupBoard.flatMap { ownStandupWords($0, now: now) } }

  func ownStandupWords(_ board: StandupBoard, now: Date = Date()) -> StandupScript? {
    StandupWords.script(board: board, instruction: aiSettings.resolvedStandupFormat, length: aiSettings.resolvedStandupLength, day: nextStandup(now: now) ?? now) { card in
      guard let task = card.taskID.flatMap({ id in self.tasks.first { $0.id == id } }) else { return nil }
      return task.projectId.flatMap { id in self.projects.first { $0.id == id }?.name }
    }
  }

  /// "19 seconds, for tomorrow at 11", for the line that opens it.
  func standupNote(now: Date = Date()) async -> String {
    await prepareStandup(now: now)
    let when = nextStandup(now: now).map { Self.standupTime($0, now: now) }
    guard let words = standupWords(now: now) else { return when.map { "Nothing to say yet, \($0)" } ?? "Nothing to say yet" }
    let seconds = words.spokenSeconds
    return ["\(seconds) second\(seconds == 1 ? "" : "s")", when].compactMap { $0 }.joined(separator: ", ")
  }

  /// "for tomorrow at 11".
  static func standupTime(_ date: Date, now: Date = Date(), calendar: Calendar = .current) -> String {
    let onTheHour = calendar.component(.minute, from: date) == 0
    let time = date.formatted(onTheHour ? .dateTime.hour() : .dateTime.hour().minute())
    let isTomorrow = calendar.date(byAdding: .day, value: 1, to: now).map { calendar.isDate($0, inSameDayAs: date) } ?? false
    let day = calendar.isDate(date, inSameDayAs: now) ? "today" : isTomorrow ? "tomorrow" : date.formatted(.dateTime.weekday(.wide))
    return "for \(day) at \(time)"
  }

  /// The name of the format in use, or that it is the person's own.
  var standupFormatName: String { StandupWriter.presets.first { $0.instruction == aiSettings.resolvedStandupFormat }?.title ?? "Your own format" }

  /// Asks the AI for a change. It starts from the words on the screen, whoever wrote them.
  func askForStandupChange(_ ask: String, remember: Bool, now: Date = Date()) async {
    if standupScript == nil, let words = standupWords(now: now) { keepStandupWords(words) }
    await reviseStandup(ask: ask, remember: remember, now: now)
  }

  func saveStandupWords(now: Date = Date()) async {
    if standupScript == nil, let words = standupWords(now: now) { keepStandupWords(words) }
    await saveStandup(now: now)
  }
}
