import Foundation
import SwiftUI
import XCTest
@testable import SerenityMac

@MainActor
final class SectionViewSmokeTests: XCTestCase {
  func testTodayIsHomeAndHasNoRouteOfItsOwn() {
    XCTAssertNil(AppSection(rawValue: "today"))
    XCTAssertEqual(DeskSidebar.places.first?.section, .home)
  }
}
