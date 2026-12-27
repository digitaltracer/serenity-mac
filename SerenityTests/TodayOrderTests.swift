import XCTest
@testable import SerenityMac

@MainActor
final class TodayOrderTests: XCTestCase {
  func testTodaysOrderIsASyncedSetting() {
    XCTAssertTrue(SettingsSyncCoordinator.allowlist.contains(AppState.todayOrderKey))
  }

  func testOrderSurvivesTheSettingsStore() {
    let order = TodayOrder(day: "2026-12-27", ids: ["B", "A"])
    XCTAssertTrue(PropertyListSerialization.propertyList(order.stored, isValidFor: .binary))
    XCTAssertEqual(TodayOrder(stored: order.stored), order)
    XCTAssertNil(TodayOrder(stored: ["ids": ["B"]]))
    XCTAssertNil(TodayOrder(stored: nil))
  }
}
