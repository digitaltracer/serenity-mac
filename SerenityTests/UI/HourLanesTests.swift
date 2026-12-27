import XCTest
@testable import SerenityMac

final class HourLanesTests: XCTestCase {
  private let calendar = Calendar.current
  private var day: Date { calendar.startOfDay(for: Date(timeIntervalSince1970: 1_798_300_000)) }

  private func item(_ id: String, _ from: Double, _ to: Double) -> PlanItem {
    PlanItem(id: id, title: id, start: day.addingTimeInterval(from * 3600), end: day.addingTimeInterval(to * 3600), kind: .task, isDone: false)
  }

  func testThingsOneAfterAnotherHaveTheWholeWidth() {
    let placed = HourLanes.placed([item("b", 10, 11), item("a", 9, 10)], atLeast: 26)
    XCTAssertEqual(placed.map(\.id), ["a", "b"])
    XCTAssertEqual(placed.map(\.columns), [1, 1])
  }

  func testWhatOverlapsStandsBesideEachOther() {
    let placed = HourLanes.placed([item("a", 9, 11), item("b", 10, 12), item("c", 11, 12)], atLeast: 26)
    XCTAssertEqual(placed.map(\.column), [0, 1, 0])
    XCTAssertEqual(placed.map(\.columns), [2, 2, 2])
  }

  func testAShortThingMakesRoomForWhatFollowsAtOnce() {
    let placed = HourLanes.placed([item("a", 9, 9.1), item("b", 9.25, 10)], atLeast: 26)
    XCTAssertEqual(placed.map(\.columns), [2, 2])
  }

  func testTheHoursGrowForWhatLiesOutside() {
    let hours = DayHours.standard
    XCTAssertEqual(HourLanes.hours([], day: hours, now: day).lowerBound, hours.start.hour)
    XCTAssertEqual(HourLanes.hours([item("a", 5.5, 6), item("b", 23, 25)], day: hours, now: day), 5...24)
  }
}
