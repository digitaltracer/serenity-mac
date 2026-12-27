import XCTest
@testable import SerenityMac

/// What the goal pages say, draw and save.
final class GoalWordsTests: XCTestCase {
  private let calendar = Calendar(identifier: .gregorian)
  private var now: Date { calendar.date(from: DateComponents(year: 2026, month: 12, day: 28, hour: 12))! }
  private func day(_ offset: Int) -> Date { calendar.date(byAdding: .day, value: offset, to: now)! }

  private func report(_ kind: GoalKind, target: Double = 40, unit: String? = "km", source: GoalSource = .manual, start: Int = -27, due: Int? = nil, logs: [(Int, Double)] = [], frame: GoalTimeframe = .monthly, paused: Date? = nil, status: GoalStatus = .active) -> GoalReport {
    let config = GoalConfig(targetCount: target, projectId: nil, priority: nil, streakDays: nil, targetRate: nil, timeframe: frame, kind: kind, source: source, startDate: day(start), dueDate: due.map(day), unit: unit, checkIns: logs.map { GoalCheckIn(date: day($0.0), amount: $0.1, note: nil) }, pausedUntil: paused)
    let goal = GoalEntity(id: "g", title: "Goal", description: nil, type: .weeklyTasks, config: config, progress: GoalProgress(current: 0, target: target, percentage: 0, isCompleted: false, periodStart: now, periodEnd: now), status: status, priority: .medium, reminders: [], createdAt: day(start), updatedAt: now, userId: nil)
    return GoalReports.report(for: goal, inputs: GoalProgressInputs(), now: now, calendar: calendar)
  }

  func testMoneyAndUnitsAreSaidAsPeopleDo() {
    XCTAssertEqual(report(.outcome, target: 3000, unit: "€").said(300), "€300")
    XCTAssertEqual(report(.outcome, unit: "books").said(1), "1 book")
    XCTAssertEqual(GoalReport.singular("entries"), "entry")
    XCTAssertEqual(report(.outcome, unit: "km").said(2.5), "2.5 km")
  }

  func testHowItStands() {
    XCTAssertEqual(report(.target, logs: [(-3, 31)]).standing, "5 km behind")
    XCTAssertEqual(report(.target, logs: [(-3, 31)], paused: day(3)).standing, "Paused this week")
    XCTAssertEqual(report(.outcome, unit: nil).standing, "Nothing counts toward it yet")
    XCTAssertEqual(report(.outcome, target: 21, due: -5, logs: [(-6, 21)], status: .completed).standing, "Finished, with 21 km")
    XCTAssertFalse(report(.target, paused: day(3)).isCounted)
  }

  func testWhereItLands() {
    XCTAssertEqual(report(.target, logs: [(-3, 31)]).outlook(now: now, calendar: calendar), "At this rate you land on 35 km by the end of the month. 9 km to go.")
    XCTAssertEqual(report(.outcome, logs: [(-3, 40)]).outlook(now: now, calendar: calendar), "Done, with 40 km.")
    XCTAssertEqual(report(.outcome, target: 40, start: -28, due: -1, logs: [(-9, 10)]).outlook(now: now, calendar: calendar)?.hasSuffix("with 30 km to go."), true)
    XCTAssertEqual(report(.outcome, target: 40, start: 0, due: 28).outlook(now: now, calendar: calendar), "Just started. 10 km a week gets you there.")
  }

  func testOneTapLogsWhatIsUsuallyLogged() {
    XCTAssertEqual(report(.outcome, target: 12, unit: "books", logs: [(-3, 1), (-9, 1)]).quickAmount, 1)
    XCTAssertEqual(report(.target, logs: [(-1, 3), (-2, 4), (-3, 5)]).quickAmount, 4)
  }

  func testTheLineStaysInsideItsBox() throws {
    let chart = try XCTUnwrap(GoalChart(report(.target, logs: [(-20, 5), (-3, 90)]), now: now, calendar: calendar))
    XCTAssertTrue((chart.steps + [chart.now]).allSatisfy { (0...1).contains($0.x) && (0...1).contains($0.y) })
    XCTAssertEqual(chart.steps.map(\.x), chart.steps.map(\.x).sorted())
    XCTAssertNil(chart.landing)
    XCTAssertEqual(calendar.component(.day, from: chart.end), 31)
    XCTAssertNil(GoalChart(report(.area), now: now, calendar: calendar))
    XCTAssertNil(GoalChart(report(.outcome), now: now, calendar: calendar), "no end, no line")
  }

  func testAFormSavesOnlyWhatCanBeCounted() {
    var form = GoalForm(kind: .target)
    form.draft.title = "Run"
    XCTAssertNil(form.finished)
    form.targetText = "12,5"
    XCTAssertNil(form.finished, "no unit yet")
    form.draft.unit = "km"
    XCTAssertEqual(form.finished?.target, 12.5)
    form.choose(.projectTasks, routines: [])
    XCTAssertNil(form.finished, "no project yet")
    var area = GoalForm(kind: .area)
    area.draft.title = "Friends"
    XCTAssertNotNil(area.finished)
  }

  func testTheNameSuggestsWhatCountsUntilOneIsChosen() {
    var form = GoalForm(kind: .target)
    form.draft.title = "Ten hours of focus"
    form.nameChanged(routines: [])
    XCTAssertEqual(form.draft.source, .focusTime)
    form.choose(.manual, routines: [])
    form.nameChanged(routines: [])
    XCTAssertEqual(form.draft.source, .manual)
  }
}
