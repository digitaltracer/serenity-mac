import Foundation
import XCTest
@testable import SerenityMac

final class PhoneShellModelTests: XCTestCase {
  func testTabsAreTodayTasksGoalsJournalInOrder() {
    XCTAssertEqual(SerenityPhoneTab.allCases.map(\.title), ["Today", "Tasks", "Goals", "Journal"])
  }

  func testSectionsWithoutATabLiveUnderToday() {
    for section in [AppSection.routines, .review, .standup, .integrations, .settings, .home] {
      XCTAssertEqual(SerenityPhoneTab.containing(section), .home, section.rawValue)
    }
    XCTAssertEqual(SerenityPhoneTab.containing(nil), .home)
    XCTAssertEqual(SerenityPhoneTab.containing(.projects), .actionHub)
    XCTAssertEqual(SerenityPhoneTab.containing(.actionHub), .actionHub)
    XCTAssertEqual(SerenityPhoneTab.containing(.goals), .goals)
    XCTAssertEqual(SerenityPhoneTab.containing(.journal), .journal)
  }

  func testOnlyTheOwningTabPushes() {
    XCTAssertEqual(SerenityPhoneTab.pushedSection(for: .home, selected: .routines), .routines)
    XCTAssertNil(SerenityPhoneTab.pushedSection(for: .goals, selected: .routines))
    XCTAssertNil(SerenityPhoneTab.pushedSection(for: .home, selected: .home))
    XCTAssertEqual(SerenityPhoneTab.pushedSection(for: .actionHub, selected: .projects), .projects)
    XCTAssertNil(SerenityPhoneTab.pushedSection(for: .home, selected: nil))
  }

  func testMoreMenuListsEverySectionWithoutATab() {
    let tabbed = Set(SerenityPhoneTab.allCases.map(\.rootSection) + [.projects])
    let rest = AppSection.navigationOrder.filter { !tabbed.contains($0) }
    XCTAssertEqual(Set(PhoneMoreMenu.sections), Set(rest))
    XCTAssertTrue(PhoneMoreMenu.sections.allSatisfy { !PhoneMoreMenu.detail(for: $0).isEmpty })
  }

  func testQuickReleaseIsATap() {
    var tracker = CaptureHoldTracker()
    let start = Date()
    tracker.press(at: start)
    XCTAssertFalse(tracker.holdBegins(at: start.addingTimeInterval(0.1)))
    XCTAssertEqual(tracker.release(), .tap)
    XCTAssertFalse(tracker.isPressed)
  }

  func testHoldThenReleaseFinishesAndHoldStartsOnce() {
    var tracker = CaptureHoldTracker()
    let start = Date()
    tracker.press(at: start)
    XCTAssertTrue(tracker.holdBegins(at: start.addingTimeInterval(CaptureHoldTracker.holdDelay)))
    XCTAssertFalse(tracker.holdBegins(at: start.addingTimeInterval(1)))
    tracker.move(width: 10, height: -20)
    XCTAssertEqual(tracker.release(), .finish)
  }

  func testSlidingAwayWhileHoldingCancelsAndSlidingBackRestores() {
    var tracker = CaptureHoldTracker()
    let start = Date()
    tracker.press(at: start)
    _ = tracker.holdBegins(at: start.addingTimeInterval(0.3))
    tracker.move(width: 0, height: -120)
    XCTAssertTrue(tracker.armedToCancel)
    tracker.move(width: 0, height: -30)
    XCTAssertFalse(tracker.armedToCancel)
    tracker.move(width: -100, height: -60)
    XCTAssertEqual(tracker.release(), .cancel)
  }

  func testMovingBeforeTheHoldStartsDoesNotArmCancel() {
    var tracker = CaptureHoldTracker()
    tracker.press(at: Date())
    tracker.move(width: 200, height: 0)
    XCTAssertFalse(tracker.armedToCancel)
    XCTAssertEqual(tracker.release(), .tap)
  }

  func testReleaseWithoutPressDoesNothing() {
    var tracker = CaptureHoldTracker()
    XCTAssertEqual(tracker.release(), .none)
  }
}

final class PhoneCaptureRouteTests: XCTestCase {
  func testCommandsAndJournalPrefixKeepTheMacRouting() {
    XCTAssertEqual(PhoneCaptureRoute.route("/slack https://acme.slack.com/archives/C123/p1700000000000100"), .command)
    XCTAssertEqual(PhoneCaptureRoute.route("/github https://github.com/acme/app/pull/12"), .command)
    XCTAssertEqual(PhoneCaptureRoute.route("Journal: slept badly"), .command)
    XCTAssertEqual(PhoneCaptureRoute.route("/slack"), .command)
  }

  func testPlainTextGoesToReview() {
    XCTAssertEqual(PhoneCaptureRoute.route("Send the Acme invoice Thursday. Ran 5 km."), .review)
    XCTAssertEqual(PhoneCaptureRoute.route("journal it later"), .review)
  }
}

final class PhoneDeepLinkTests: XCTestCase {
  func testWidgetLinksResolve() {
    XCTAssertEqual(PhoneDeepLink(URL(string: "serenity://capture?voice=1")!), .capture(voice: true))
    XCTAssertEqual(PhoneDeepLink(URL(string: "serenity://capture")!), .capture(voice: false))
    XCTAssertEqual(PhoneDeepLink(URL(string: "serenity://focus")!), .focus)
    XCTAssertEqual(PhoneDeepLink(URL(string: "serenity://routines")!), .routines)
    XCTAssertEqual(PhoneDeepLink(URL(string: "serenity://goals?id=run")!), .goal("run"))
    XCTAssertEqual(PhoneDeepLink(URL(string: "serenity://today")!), .today)
  }

  func testOtherLinksAreIgnored() {
    XCTAssertNil(PhoneDeepLink(URL(string: "https://serenity.app/capture")!))
    XCTAssertNil(PhoneDeepLink(URL(string: "serenity://somewhere")!))
  }
}
