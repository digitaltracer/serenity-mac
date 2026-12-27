import XCTest
@testable import SerenityMac

@MainActor
final class DeskJournalTests: XCTestCase {
  private let calendar = Calendar.current
  private func date(_ month: Int, _ day: Int, _ hour: Int = 9) -> Date { calendar.date(from: DateComponents(year: 2026, month: month, day: day, hour: hour))! }
  private func entry(_ text: String, _ date: Date) -> JournalEntryEntity {
    JournalEntryEntity(id: UUID().uuidString, title: nil, content: text, date: date, tags: [], createdAt: date, updatedAt: date, pinned: false, mood: nil, attachments: [], userId: nil)
  }

  func testAMonthCountsWordsForEachDay() {
    let all = [entry("one two three", date(12, 1)), entry("four five", date(12, 1, 20)), entry("six", date(12, 27)), entry("elsewhere", date(11, 30))]
    let month = JournalMonth(all, containing: date(12, 27), now: date(12, 27))
    XCTAssertEqual(month.words.count, 31)
    XCTAssertEqual(month.words[0], 5)
    XCTAssertEqual(month.words[26], 1)
    XCTAssertEqual(month.entries, 3)
    XCTAssertEqual(month.daysWritten, 2)
    XCTAssertEqual(month.today, 26)
  }

  func testAnEntryWithoutWordsStillStandsInTheMonth() {
    let month = JournalMonth([entry("", date(12, 3))], containing: date(12, 3), now: date(12, 27))
    XCTAssertEqual(month.daysWritten, 1)
    XCTAssertGreaterThanOrEqual(month.height(2), 0.09)
    XCTAssertEqual(month.height(3), 0)
  }

  func testNoMarkTouchesToday() {
    let month = JournalMonth([], containing: date(12, 27), now: date(12, 27))
    XCTAssertEqual(month.words.indices.map(month.mark).filter { !$0.isEmpty }, ["1", "7", "14", "21", "Today"])
    let earlier = JournalMonth([], containing: date(11, 5), now: date(12, 27))
    XCTAssertNil(earlier.today)
    XCTAssertEqual(earlier.words.indices.map(earlier.mark).filter { !$0.isEmpty }, ["1", "7", "14", "21", "28"])
  }

  func testADayIsNamedAsShortAsItCanBe() {
    let now = date(12, 27)
    XCTAssertEqual(DeskWords.journalDay(date(12, 27), now: now), "Today")
    XCTAssertEqual(DeskWords.journalDay(date(12, 26), now: now), "Yesterday")
    XCTAssertTrue(DeskWords.journalDay(date(12, 25), now: now).hasSuffix("25"))
    XCTAssertTrue(DeskWords.journalDay(calendar.date(byAdding: .year, value: -1, to: now)!, now: now).contains("2025"))
  }
}
