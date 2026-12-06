import Foundation

/// The words for the notifications at the end of a focus session.
enum FocusEndSummary {
  struct Message: Equatable {
    let title: String
    let body: String
  }

  static let identifierPrefix = "focus:"

  static func timesUpIdentifier(blockID: String) -> String { "\(identifierPrefix)timesup:\(blockID)" }
  static func doneIdentifier(blockID: String) -> String { "\(identifierPrefix)done:\(blockID)" }

  /// "Focus done · 2 h on Sync fixes" / "Logged to Deep work: 4.5 of 15 h this week. One task still open."
  static func finished(title: String, minutes: Double, goal: GoalReport?, openTasks: Int) -> Message {
    var parts: [String] = []
    if let goal {
      let period: String
      switch goal.goal.config.timeframe {
      case .daily: period = " today"
      case .weekly: period = " this week"
      case .monthly: period = " this month"
      }
      let unit = goal.unit.isEmpty ? "" : " \(goal.unit)"
      let periodic = goal.kind == .target ? period : ""
      parts.append("Logged to \(goal.goal.title): \(GoalReport.format(goal.current)) of \(GoalReport.format(goal.target))\(unit)\(periodic).")
    } else {
      parts.append("\(TodayBriefing.durationText(minutes: minutes)) logged.")
    }
    switch openTasks {
    case 0: break
    case 1: parts.append("One task still open.")
    default: parts.append("\(openTasks) tasks still open.")
    }
    return Message(
      title: "Focus done · \(TodayBriefing.durationText(minutes: minutes)) on \(title)",
      body: parts.joined(separator: " ")
    )
  }

  /// Fires when the planned time runs out while the session is still going.
  static func timesUp(title: String, plannedMinutes: Double) -> Message {
    Message(
      title: "Time's up · \(TodayBriefing.durationText(minutes: plannedMinutes)) on \(title)",
      body: "Finish to log it, or add five minutes from the Lock Screen."
    )
  }

  /// The goal a finished session counted toward: its own, else the first focus-time goal.
  static func goal(for block: FocusBlockEntity, in reports: [GoalReport]) -> GoalReport? {
    if let id = block.goalId, let report = reports.first(where: { $0.goal.id == id }) { return report }
    return reports.first { $0.goal.status == .active && $0.source == .focusTime }
  }
}
