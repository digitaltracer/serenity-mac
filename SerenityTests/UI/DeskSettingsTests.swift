import XCTest
@testable import SerenityMac

@MainActor
final class DeskSettingsTests: XCTestCase {
  private let calendar = Calendar.current
  private var now: Date { calendar.date(from: DateComponents(year: 2026, month: 12, day: 27, hour: 13))! }
  private func used(_ daysAgo: Int, _ cost: Double?, model: String = "a", _ operation: AIUsageOperation = .quickadd) -> AIUsageEntity {
    AIUsageEntity(id: UUID().uuidString, timestamp: calendar.date(byAdding: .day, value: -daysAgo, to: now)!, provider: .openai, operation: operation, model: model, promptTokens: 100, completionTokens: 10, totalTokens: 110, totalCostUSD: cost)
  }

  func testCostsAreCountedInTheChosenTimeOnly() {
    let all = [used(0, 1), used(6, 2), used(7, 4), used(29, 8), used(30, 16)]
    XCTAssertEqual(CostBook(all, span: .week, now: now).total, 3)
    XCTAssertEqual(CostBook(all, span: .month, now: now).total, 15)
    XCTAssertEqual(CostBook(all, span: .all, now: now).total, 31)
  }

  func testTheBarsAddUpAndEndToday() {
    let all = [used(0, 1), used(6, 2), used(20, 4), used(400, 8)]
    for span in CostBook.Span.allCases {
      let book = CostBook(all, span: span, now: now)
      XCTAssertEqual(book.bars.reduce(0) { $0 + $1.cost }, book.total, accuracy: 0.0001)
      XCTAssertEqual(book.bars.filter(\.isNow).count, 1)
      XCTAssertEqual(book.bars.last?.isNow, true)
      XCTAssertLessThanOrEqual(book.bars.count, 31)
    }
    XCTAssertEqual(CostBook(all, span: .week, now: now).bars.count, 7)
  }

  func testAModelWithoutAPriceIsNotFree() {
    let book = CostBook([used(0, 1), used(0, nil, model: "own")], span: .week, now: now)
    XCTAssertEqual(book.unpriced, ["own"])
    XCTAssertEqual(book.shares { CostBook.model($0.model) }.map(\.cost), [1, nil])
  }

  /// Links, the menu and nudges still ask for the old tabs.
  func testEveryOldTabHasItsPlace() {
    for tab in [SettingsTab.appearance, .nudges, .aiProvider, .costCenter, .backend, .auth, .appLock, .database, .diagnostics, .claude] {
      XCTAssertTrue(DeskSettingsPage.Part.allCases.contains(DeskSettingsPage.Part(tab)))
    }
    for part in DeskSettingsPage.Part.allCases { if let tab = part.tab { XCTAssertEqual(DeskSettingsPage.Part(tab), part) } }
    XCTAssertEqual(DeskSettingsPage.Part.allCases.filter { $0.tab == nil }, [.connections])
  }
}
