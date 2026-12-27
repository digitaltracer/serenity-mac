import XCTest
@testable import SerenityMac

final class MonthShapeTests: XCTestCase {
  private let calendar: Calendar = {
    var c = Calendar(identifier: .gregorian)
    c.timeZone = TimeZone(identifier: "Asia/Kolkata")!
    c.firstWeekday = 2
    return c
  }()

  private func at(_ hour: Int, day: Int = 27, month: Int = 12) -> Date { calendar.date(from: DateComponents(year: 2026, month: month, day: day, hour: hour))! }

  private func routine(_ id: String, _ schedule: RoutineSchedule = .daily, from: Date, archived: Bool = false) -> RoutineEntity {
    RoutineEntity(id: id, title: id, schedule: schedule, timeOfDay: .anytime, archived: archived, createdAt: from, updatedAt: from)
  }

  private func check(_ id: String, _ day: Int, _ status: RoutineCheckStatus = .done) -> RoutineCheckEntity {
    RoutineCheckEntity(routineId: id, day: RoutineDay.key(for: at(0, day: day), calendar: calendar), status: status, createdAt: at(8), updatedAt: at(8))
  }

  func testKeptCountsWhatWasDueThatDay() {
    let old = at(8, day: 1, month: 10)
    let month = MonthShape.kept(
      routines: [routine("walk", from: old), routine("read", from: at(8, day: 20)), routine("monday", .weekdays([2]), from: old), routine("gone", from: old, archived: true)],
      checks: [check("walk", 27), check("walk", 21), check("read", 21), check("monday", 21), check("gone", 21), check("read", 26, .skipped)],
      now: at(13), calendar: calendar
    )
    XCTAssertEqual(month.days.count, 28)
    XCTAssertEqual(month.days[0].date, at(0, day: 30, month: 11))
    XCTAssertEqual(month.days[27], MonthShape.Day(date: at(0), amount: 1, of: 2))
    XCTAssertEqual(month.days[21], MonthShape.Day(date: at(0, day: 21), amount: 3, of: 3))
    XCTAssertEqual(month.days[26].amount, 0)
    XCTAssertEqual(month.days[1].of, 1, "Reading began later")
  }

  func testUntilThreeInTheMorningItIsStillTheDayBefore() {
    XCTAssertEqual(MonthShape.kept(routines: [], checks: [], now: at(2), calendar: calendar).days.last?.date, at(0, day: 26))
  }

  func testWordsOfADayAddUp() {
    func entry(_ text: String, _ date: Date) -> JournalEntryEntity { JournalEntryEntity(id: text, title: nil, content: text, date: date, tags: [], createdAt: date, updatedAt: date, pinned: false, mood: nil, attachments: [], userId: nil) }
    let month = MonthShape.words([entry("one two\nthree", at(9)), entry("four  five", at(20)), entry("long ago", at(9, day: 1, month: 6))], now: at(21), calendar: calendar)
    XCTAssertEqual(month.days[27].amount, 5)
    XCTAssertEqual(month.days.reduce(0) { $0 + $1.amount }, 5)
    XCTAssertGreaterThan(month.wordsHill(MonthShape.u(day: 27)), month.wordsHill(MonthShape.u(day: 20)))
  }

  func testPlacesAndMarks() {
    XCTAssertEqual((0..<28).map { MonthShape.day(at: MonthShape.u(day: $0)) }, Array(0..<28))
    // 30 November was a Monday, where this calendar's week begins.
    XCTAssertEqual(MonthShape.words([], now: at(9), calendar: calendar).marks(calendar: calendar), [0, 7, 14, 21, 27])
    var sunday = calendar
    sunday.firstWeekday = 1
    XCTAssertEqual(MonthShape.words([], now: at(9), calendar: calendar).marks(calendar: sunday), [0, 6, 13, 20, 27])
  }
}
