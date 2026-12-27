import Foundation
import XCTest
@testable import SerenityMac

/// The numbers and words of the review's page.
final class ReviewWordsTests: XCTestCase {
  private let calendar: Calendar = {
    var calendar = Calendar(identifier: .iso8601)
    calendar.timeZone = TimeZone(identifier: "UTC")!
    return calendar
  }()
  /// 16 November 2026 is a Monday; the week before it is reviewed.
  private func date(_ day: Int, _ hour: Int = 12) -> Date { calendar.date(from: DateComponents(year: 2026, month: 11, day: day, hour: hour))! }
  private var format: RecapFormat { RecapFormat(calendar: calendar, locale: Locale(identifier: "en_GB")) }

  private func task(_ id: String, done: Date? = nil, due: Date? = nil, tags: [String] = []) -> TaskEntity {
    TaskEntity(id: id, title: id, description: nil, completed: done != nil, completedAt: done, priority: .medium, dueDate: due, projectId: nil, tags: tags, createdAt: date(2), updatedAt: done ?? date(2), subtasks: [], recurring: nil, userId: nil)
  }

  private func page(_ tasks: [TaskEntity], finished: Date? = nil, change: (inout WeeklyReviewPayload) -> Void = { _ in }) -> ReviewPage {
    var inputs = WeeklyRecapInputs()
    inputs.tasks = tasks
    inputs.focusBlocks = [FocusBlockEntity(id: "f", title: "Write", start: date(10, 9), end: date(10, 11), goalId: nil, taskIds: [], status: .done, startedAt: date(10, 9), finishedAt: date(10, 11), loggedMinutes: 90, createdAt: date(10), updatedAt: date(10))]
    let recap = WeeklyRecap.build(inputs: inputs, weekStart: date(9, 0), now: date(16, 9), calendar: calendar, locale: Locale(identifier: "en_GB"))
    var review = WeeklyReviewEntity(weekKey: "2026-W46", weekStart: date(9, 0), completedAt: finished, createdAt: date(16), updatedAt: date(16))
    change(&review.payload)
    return ReviewPage(recap: recap, review: review, tasks: tasks, format: format)
  }

  func testADayHasItsFocusAndItsMeetingsAtTheirRealLength() {
    let page = page([task("sync", due: date(10, 14), tags: ["google-calendar", "google-end-\(Int(date(10, 15).timeIntervalSince1970))"])])
    XCTAssertEqual(page.bars.count, 7)
    XCTAssertEqual(page.bars[1].focus, 1.5, accuracy: 0.001)
    XCTAssertEqual(page.bars[1].meetings, 1, accuracy: 0.001)
    XCTAssertEqual(page.bars[2].meetings, 0)
  }

  func testWhatIsDecidedNoLongerWaits() {
    let tasks = [task("a", due: date(10, 0)), task("b", due: date(11, 0)), task("c", done: date(12))]
    let before = page(tasks)
    XCTAssertEqual(before.undecided, 2)
    XCTAssertEqual(before.note, "1 finished, 2 to settle")
    XCTAssertEqual(page(tasks) { $0.carry["a"] = .someday }.undecided, 1)
    let closed = page(tasks, finished: date(16))
    XCTAssertEqual(closed.undecided, 0)
    XCTAssertEqual(closed.note, "Finished for this week")
  }

  func testAPickIsNotOfferedAgain() {
    let tasks = [task("a", due: date(10, 0))], offered = page(tasks).suggestions
    XCTAssertEqual(offered.map(\.taskId), ["a"])
    let after = page(tasks) { $0.picks = offered }
    XCTAssertTrue(after.suggestions.isEmpty)
    XCTAssertEqual(after.number(.next).number, "1")
  }

  func testSaysWhatFinishingChanged() {
    let changes = page([], finished: date(16)) { payload in
      payload.carry = ["a": .drop, "b": .thisWeek]
      payload.pausedGoalIds = ["g"]
    }.changes
    XCTAssertEqual(changes, ["1 moved to the end of the week", "1 let go", "1 goal paused for the week"])
  }

  // MARK: Settings

  private func key(_ provider: AICredentialProvider, chosen: String? = nil, models: [String] = []) -> AICredentialEntity {
    let json = models.isEmpty ? "{}" : "{\"\(AICredentialModelList.modelsKey)\":[\(models.map { "\"\($0)\"" }.joined(separator: ","))]}"
    return AICredentialEntity(id: "k", provider: provider, name: "Mine", apiKeyEncrypted: "", modelPreference: chosen, enabled: true, priority: 0, metadataJSON: json, lastUsedAt: nil, totalRequests: 0, totalTokens: 0, successCount: 0, errorCount: 0, lastError: nil, lastErrorAt: nil, createdAt: date(1), updatedAt: date(1))
  }

  func testAChosenModelIsAlwaysAmongTheChoices() {
    XCTAssertEqual(SettingsWords.models(key(.openai, models: ["one", "two"]), catalogue: [:]).map(\.value), ["", "one", "two"])
    XCTAssertTrue(SettingsWords.models(key(.openai, chosen: "old", models: ["one"]), catalogue: [:]).contains { $0.value == "old" && $0.title.contains("no longer offered") })
    XCTAssertTrue(SettingsWords.models(key(.custom, chosen: "own"), catalogue: [:]).contains { $0.value == "own" })
  }

  func testAKeyIsCheckedAgainOnceItChanges() {
    var form = KeyForm()
    form.key = "abc"
    form.check = .good(models: ["one"])
    form.model = "one"
    XCTAssertTrue(form.isComplete)
    form.provider = .custom
    XCTAssertEqual(form.check, .none)
    XCTAssertEqual(form.model, "")
    XCTAssertFalse(form.isComplete, "its address is missing")
    form.domain = "https://example.com"
    form.check = .good(models: [])
    form.key = "abcd"
    XCTAssertEqual(form.check, .none)
  }

  func testASecondKeyOfOneProviderGetsANameOfItsOwn() {
    var form = KeyForm()
    form.provider = .openai
    var first = key(.openai), second = key(.openai)
    XCTAssertEqual(form.savedName(besides: [first]), "OpenAI")
    (first.name, second.name) = ("OpenAI", "OpenAI 2")
    XCTAssertEqual(form.savedName(besides: [first, second]), "OpenAI 3")
    form.name = " OpenAI "
    XCTAssertTrue(form.isTaken(besides: [first]))
    form.provider = .gemini
    XCTAssertFalse(form.isTaken(besides: [first]))
  }

  func testSaysWhereARecordingGoes() {
    XCTAssertEqual(SettingsWords.voicePrivacy(key: nil, sorter: nil, device: "this iPhone"), "Recordings stay on this iPhone and are deleted straight after. The words are sorted into tasks and notes on this iPhone.")
    XCTAssertTrue(SettingsWords.voicePrivacy(key: key(.openai), sorter: key(.anthropic), device: "this iPhone").hasPrefix("Recordings go to Mine and are deleted from this iPhone"))
  }

  /// 9.75 h of 20 is shown as 9.8, so 10.2 are missing, wherever it is said.
  func testWhatIsMissingAddsUpWithWhatIsShown() {
    let focus = WeeklyRecap.FocusMetric(hours: 9.75, baseline: nil, target: 20, goalId: nil, emptyDays: [])
    XCTAssertEqual(ReviewPage.hours(focus.hours), 9.8.formatted())
    XCTAssertEqual(focus.missing, 10.2)
    XCTAssertEqual(WeeklyRecap.FocusMetric(hours: 21, baseline: nil, target: 20, goalId: nil, emptyDays: []).missing, -1)
    XCTAssertNil(WeeklyRecap.FocusMetric(hours: 3, baseline: nil, target: nil, goalId: nil, emptyDays: []).missing)
  }
}
