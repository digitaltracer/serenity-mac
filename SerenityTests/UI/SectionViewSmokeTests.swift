import Foundation
import SwiftUI
import XCTest
@testable import SerenityMac

@MainActor
final class SectionViewSmokeTests: XCTestCase {
  func testIntegrationsSectionViewCanBeConstructed() {
    let state = AppState(
      serenityCloudAdapter: nil,
      externalPostgresAdapter: nil
    )

    let view = IntegrationsSectionView().environmentObject(state)
    XCTAssertNotNil(view)
  }

  func testWeeklyReviewSectionViewCanBeConstructed() {
    let state = AppState(
      serenityCloudAdapter: nil,
      externalPostgresAdapter: nil
    )

    let view = WeeklyReviewSectionView().environmentObject(state)
    XCTAssertNotNil(view)
  }

  func testTodayIsHomeAndHasNoRouteOfItsOwn() {
    XCTAssertNil(AppSection(rawValue: "today"))
    XCTAssertEqual(DeskSidebar.places.first?.section, .home)
  }
}
