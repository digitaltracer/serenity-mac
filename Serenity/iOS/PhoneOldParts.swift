#if os(iOS)
import SwiftUI

// What the screens still in the old look share. Goes with the last of them.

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
