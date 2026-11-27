import Foundation
import XCTest
@testable import SerenityMac

final class FocusEndSummaryTests: XCTestCase {
  private func report(kind: GoalKind = .target, timeframe: GoalTimeframe = .weekly, source: GoalSource = .focusTime, hours: Double) -> GoalReport {
    var config = GoalConfig(targetCount: 15, projectId: nil, priority: nil, streakDays: nil, targetRate: nil, timeframe: timeframe, kind: kind, source: source)
    config.unit = "h"
    let start = Date(timeIntervalSince1970: 1_800_000_000)
    let goal = GoalEntity(
      id: "deep", title: "Deep work", description: nil, type: .weeklyTasks, config: config,
      progress: GoalProgress(current: 0, target: 15, percentage: 0, isCompleted: false, periodStart: start, periodEnd: start),
      status: .active, priority: .medium, reminders: [], createdAt: start, updatedAt: start, userId: nil
    )
    let inputs = GoalProgressInputs(focusHours: [(date: start, hours: hours, goalId: nil)])
    return GoalReports.report(for: goal, inputs: inputs, now: start.addingTimeInterval(60))
  }

  func testFinishedSaysWhereTheTimeWentAndWhatIsOpen() {
    let goal = report(hours: 4.5)
    let message = FocusEndSummary.finished(title: "Sync fixes", minutes: 120, goal: goal, openTasks: 1)
    XCTAssertEqual(message.title, "Focus done · 2 h on Sync fixes")
    XCTAssertEqual(message.body, "Logged to Deep work: \(GoalReport.format(goal.current)) of 15 h this week. One task still open.")
  }

  func testWithoutAGoalItSaysHowLong() {
    let message = FocusEndSummary.finished(title: "Focus", minutes: 25, goal: nil, openTasks: 3)
    XCTAssertEqual(message.body, "25 min logged. 3 tasks still open.")
  }

  func testTimesUp() {
    XCTAssertEqual(FocusEndSummary.timesUp(title: "Sync fixes", plannedMinutes: 90).title, "Time's up · 1.5 h on Sync fixes")
  }

  func testTheSessionsOwnGoalWinsOverOtherFocusGoals() {
    let start = Date()
    var block = FocusBlockEntity(id: "b", title: "x", start: start, end: start, goalId: nil, taskIds: [], status: .done,
                                 startedAt: start, finishedAt: start, loggedMinutes: 30, createdAt: start, updatedAt: start)
    let focusGoal = report(hours: 1)
    XCTAssertEqual(FocusEndSummary.goal(for: block, in: [focusGoal])?.goal.id, "deep")
    block.goalId = "missing"
    XCTAssertEqual(FocusEndSummary.goal(for: block, in: [focusGoal])?.goal.id, "deep")
    XCTAssertNil(FocusEndSummary.goal(for: block, in: [report(source: .manual, hours: 0)]))
  }
}
