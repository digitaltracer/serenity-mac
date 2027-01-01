import XCTest
@testable import SerenityMac

final class DeskReadTests: XCTestCase {
  private let calendar = Calendar.current
  /// Sunday 27 December 2026, 1:20 PM.
  private var now: Date { calendar.date(from: DateComponents(year: 2026, month: 12, day: 27, hour: 13, minute: 20))! }

  private func project(_ name: String) -> ProjectEntity {
    ProjectEntity(id: name, name: name, description: nil, color: "#6F8FD8", icon: nil, createdAt: now, updatedAt: now, archived: false, userId: nil)
  }

  private func read(_ text: String) -> DeskReading { DeskReading.read(text, projects: [project("Home"), project("Q1 Launch")], now: now) }

  private func day(_ day: Int, _ month: Int = 12, _ year: Int = 2026) -> Date { calendar.date(from: DateComponents(year: year, month: month, day: day))! }

  func testLinesThatNameADeadlineGoToTheProvider() {
    for line in ["Remind me to get a haircut before the event on 12th", "Get a haircut before the 12th", "Renew it by friday", "Send it by the end of the month", "Pay it by 3 March"] {
      XCTAssertTrue(DeskReading.namesDeadline(line), line)
    }
    for line in ["Call mum tomorrow", "Stop by the shop", "Read the book by Orwell", "Beforehand, check the list"] {
      XCTAssertFalse(DeskReading.namesDeadline(line), line)
    }
  }

  func testReadsDayTimeLengthAndProjectAndMarksThem() {
    let text = "Call the bank tomorrow at 4pm for 20 min #home", found = read(text)
    XCTAssertEqual(found.title, "Call the bank")
    XCTAssertEqual(found.day, day(28))
    XCTAssertEqual(found.hour, 16)
    XCTAssertEqual(found.minutes, 20)
    XCTAssertEqual(found.projectID, "Home")
    XCTAssertEqual(found.marks.map { (text as NSString).substring(with: $0) }, ["tomorrow", "at 4pm", "for 20 min", "#home"])
  }

  func testABareHourIsTheOneMostLikelyMeant() {
    XCTAssertEqual(read("Call mum at 6").hour, 18)
    XCTAssertEqual(read("Stand-up at 9:30").hour, 9.5)
    XCTAssertEqual(read("Lunch at 12").hour, 12)
    XCTAssertEqual(read("Train 17:45").hour, 17.75)
    XCTAssertNil(read("Aim at 80 percent").hour)
  }

  func testWeekdaysAreTheNextOnesToCome() {
    XCTAssertEqual(read("Dentist on Friday").day, day(1, 1, 2027))
    XCTAssertEqual(read("Dentist on Friday").title, "Dentist")
    XCTAssertEqual(read("Clean the car Sunday").day, day(3, 1, 2027))
    XCTAssertEqual(read("Lunch with Ana tomorrow afternoon").hour, 15)
    XCTAssertEqual(read("Read tonight").hour, 20)
  }

  func testDatesInWords() {
    XCTAssertEqual(read("Renew the passport by 14 January").day, day(14, 1, 2027))
    XCTAssertEqual(read("Renew the passport by 14 January").title, "Renew the passport")
  }

  func testRepeats() {
    XCTAssertEqual(read("Water the plants every week").repeats, TaskRecurringPattern(type: .weekly, interval: 1, endDate: nil))
    XCTAssertEqual(read("Water the plants every weekday").repeats, TaskRecurringPattern(type: .daily, interval: 1, endDate: nil, weekdaysOnly: true))
    XCTAssertEqual(read("Water the plants every 10 days").repeats, TaskRecurringPattern(type: .custom, interval: 10, endDate: nil))
  }

  func testPlainWordsStayAsTheyAre() {
    for text in ["Review #482", "Buy 3 lamps", "Read chapter 12", "Draft the May report", "Fix the 5 mm gap"] {
      XCTAssertEqual(read(text).title, text)
      XCTAssertTrue(read(text).marks.isEmpty, text)
    }
    XCTAssertEqual(read("tomorrow").title, "Tomorrow")
  }

  func testAnUnknownHashIsATag() {
    XCTAssertEqual(read("Scan the letter #insurance").tags, ["insurance"])
    XCTAssertEqual(DeskReading.projects(for: "Scan it #q1", in: [project("Q1 Launch")]).map(\.id), ["Q1 Launch"])
  }

  func testSeveralThings() {
    XCTAssertEqual(DeskReading.parts("Call mum at 6, buy milk and oranges, book the dentist tomorrow"), ["Call mum at 6", "buy milk and oranges", "book the dentist tomorrow"])
    XCTAssertEqual(DeskReading.parts("Write to Ana, the designer").count, 1)
    XCTAssertEqual(DeskReading.parts("Buy milk and oranges").count, 1)
    XCTAssertEqual(DeskReading.parts("Buy bread, milk, eggs").count, 1)
    XCTAssertTrue(DeskReading.needsHelp("I talked to Meera about the invoice. She wants it by the end of the week, with the hours"))
    XCTAssertFalse(DeskReading.needsHelp("Call mum"))
  }

  // MARK: The day in order

  private func shape(_ entries: [DayShape.Entry], now: Double = 13.333) -> DayShape { DayShape(now: now, dayEnd: 18, entries: entries) }
  private func entry(_ id: String, _ minutes: Double, at hour: Double? = nil, _ kind: DayShape.Entry.Kind = .task) -> DayShape.Entry {
    DayShape.Entry(id: id, title: id, kind: kind, hour: hour, minutes: minutes)
  }

  func testAShorterThingGoesFirstWhenALongOneDoesNotFit() {
    let flow = DayFlow.make(shape([entry("long", 120), entry("short", 60), entry("sync", 30, at: 14.5, .meeting)]))
    XCTAssertEqual(flow.stops.map(\.id), ["short", "sync", "long"])
    XCTAssertEqual(flow.figure, .finishedBy(17))
  }

  func testTheFigureSaysWhatIsTrue() {
    XCTAssertEqual(DayFlow.make(shape([])).figure, .allDone)
    XCTAssertEqual(DayFlow.make(shape([entry("gym", 60, at: 18.5)])).figure, .freeUntil(18.5))
    XCTAssertEqual(DayFlow.make(shape([entry("sync", 60, at: 13, .meeting)])).figure, .until("sync", 14))
    XCTAssertEqual(DayFlow.make(shape([entry("missed", 30, at: 9)])).figure, .waiting(1))
    XCTAssertEqual(DayFlow.make(shape([entry("a", 600), entry("b", 300)])).figure, .left(minutes: 900))
  }

  func testMarksKeepClearOfNowAndTheEdge() {
    let flow = DayFlow.make(shape([entry("a", 30)]))
    XCTAssertEqual(flow.marks, [15, 17, 19, 21])
  }
}
