import XCTest

/// Walks the iPhone app and keeps a screenshot of each screen. It adds one task named
/// `Sync check <stamp>` so a sync round trip can be confirmed on another device.
/// Skipped unless `SERENITY_TOUR` is set (`TEST_RUNNER_SERENITY_TOUR=1` from xcodebuild).
final class SerenityTourUITests: XCTestCase {
  private var app: XCUIApplication!
  private var n = 0

  override func setUp() {
    continueAfterFailure = true
  }

  private func shot(_ name: String) {
    n += 1
    usleep(800_000)
    let attachment = XCTAttachment(screenshot: XCUIScreen.main.screenshot())
    attachment.name = String(format: "%02d-%@", n, name)
    attachment.lifetime = .keepAlways
    add(attachment)
  }

  @discardableResult
  private func tap(_ element: XCUIElement, _ what: String, timeout: TimeInterval = 10) -> Bool {
    guard element.waitForExistence(timeout: timeout) else {
      XCTFail("no \(what)")
      shot("missing-\(what.replacingOccurrences(of: " ", with: "-"))")
      return false
    }
    element.tap()
    return true
  }

  private func tab(_ title: String) {
    tap(app.buttons[title].firstMatch, "\(title) tab")
    sleep(1)
  }

  private func dismissSheet() {
    let window = app.windows.firstMatch
    window.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.08))
      .press(forDuration: 0.05, thenDragTo: window.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.95)))
    sleep(1)
  }

  /// Screenshots of the main screens for the README; changes nothing in the app's data.
  func testReadmeScreens() throws {
    guard ProcessInfo.processInfo.environment["SERENITY_TOUR"] != nil else {
      throw XCTSkip("set TEST_RUNNER_SERENITY_TOUR=1")
    }
    app = XCUIApplication()
    app.launch()
    XCTAssertTrue(app.buttons["Today"].firstMatch.waitForExistence(timeout: 40))
    sleep(2)
    for _ in 0..<3 where app.navigationBars.buttons.firstMatch.exists {
      app.navigationBars.buttons.firstMatch.tap()
      sleep(1)
    }
    tab("Today")
    for _ in 0..<3 { app.swipeDown() }
    shot("today")
    app.swipeUp()
    shot("today-more")
    for (name, title) in [("tasks", "Tasks"), ("goals", "Goals"), ("journal", "Journal")] {
      tab(title)
      sleep(1)
      shot(name)
    }
    tab("Today")
    for _ in 0..<3 { app.swipeDown() }
    if tap(app.buttons["More: routines, stand-up, weekly review, settings"].firstMatch, "More") {
      sleep(1)
      shot("more")
      if tap(app.buttons.matching(NSPredicate(format: "label BEGINSWITH 'Settings'")).firstMatch, "Settings", timeout: 5),
         tap(app.buttons["Nudges"].firstMatch, "Nudges", timeout: 5) {
        shot("nudges")
      }
    }
  }

  /// Opens Settings › Nudges and keeps a screenshot of each part of it.
  func testNudgeSettings() throws {
    guard ProcessInfo.processInfo.environment["SERENITY_TOUR"] != nil else {
      throw XCTSkip("set TEST_RUNNER_SERENITY_TOUR=1")
    }
    app = XCUIApplication()
    app.launch()
    XCTAssertTrue(app.buttons["Today"].firstMatch.waitForExistence(timeout: 40))
    sleep(2)
    shot("launch")
    let nudgesTab = app.buttons["Nudges"].firstMatch
    if !nudgesTab.exists {
      let more = app.buttons["More: routines, stand-up, weekly review, settings"].firstMatch
      // The app reopens on the last screen, so back out of any pushed page first.
      for _ in 0..<3 where !more.isHittable && app.navigationBars.buttons.firstMatch.exists {
        app.navigationBars.buttons.firstMatch.tap()
        sleep(1)
      }
      for _ in 0..<4 where !more.isHittable { app.swipeDown() }
      shot("today-top")
      guard tap(more, "More"),
            tap(app.buttons.matching(NSPredicate(format: "label BEGINSWITH 'Settings'")).firstMatch, "Settings", timeout: 5)
      else { return }
    }
    guard tap(nudgesTab, "Nudges", timeout: 5) else { return }
    shot("nudges-top")
    app.swipeUp()
    shot("nudges-bottom")
  }

  /// Opens Settings › AI Provider, which refreshes week-old model lists, then refreshes one key by hand.
  func testModelRefresh() throws {
    guard ProcessInfo.processInfo.environment["SERENITY_TOUR"] != nil else {
      throw XCTSkip("set TEST_RUNNER_SERENITY_TOUR=1")
    }
    app = XCUIApplication()
    app.launch()
    XCTAssertTrue(app.buttons["Today"].firstMatch.waitForExistence(timeout: 40))
    sleep(2)
    let aiTab = app.buttons.matching(NSPredicate(format: "label BEGINSWITH 'AI Provider'")).firstMatch
    if !aiTab.exists {
      guard tap(app.buttons["More: routines, stand-up, weekly review, settings"].firstMatch, "More"),
            tap(app.buttons.matching(NSPredicate(format: "label BEGINSWITH 'Settings'")).firstMatch, "Settings", timeout: 5)
      else { return }
    }
    guard tap(aiTab, "AI Provider", timeout: 5) else { return }
    for i in 0..<5 {
      sleep(2)
      shot("ai-provider-\(i)")
    }
    let refresh = app.buttons.matching(NSPredicate(format: "label BEGINSWITH 'Refresh models for'")).firstMatch
    var tries = 0
    while !refresh.isHittable && tries < 6 {
      app.swipeUp()
      tries += 1
    }
    shot("ai-provider-keys")
    print("SERENITY_REFRESH_BUTTONS: \(app.buttons.matching(NSPredicate(format: "label BEGINSWITH 'Refresh models for'")).count)")
    if tap(refresh, "refresh button") {
      usleep(400_000)
      shot("refreshing")
      sleep(3)
      shot("refreshed")
    }
  }

  func testTour() throws {
    guard ProcessInfo.processInfo.environment["SERENITY_TOUR"] != nil else {
      throw XCTSkip("set TEST_RUNNER_SERENITY_TOUR=1")
    }
    addUIInterruptionMonitor(withDescription: "System alerts") { alert in
      for title in ["Allow", "OK", "Allow While Using App", "Continue"] where alert.buttons[title].exists {
        alert.buttons[title].tap()
        return true
      }
      return false
    }

    app = XCUIApplication()
    app.launch()
    XCTAssertTrue(app.buttons["Today"].firstMatch.waitForExistence(timeout: 40), app.debugDescription)
    sleep(3)
    shot("today")
    app.swipeUp()
    shot("today-scrolled")
    app.swipeDown()

    if tap(app.buttons["More: routines, stand-up, weekly review, settings"].firstMatch, "More") {
      sleep(1)
      shot("more")
      if tap(app.buttons.matching(NSPredicate(format: "label BEGINSWITH 'Settings'")).firstMatch, "Settings", timeout: 5) {
        sleep(2)
        shot("settings")
        app.swipeUp()
        shot("settings-scrolled")
      }
      dismissSheet()
      if app.buttons["Done"].firstMatch.exists { app.buttons["Done"].firstMatch.tap() }
    }

    tab("Tasks")
    shot("tasks")
    if let expected = ProcessInfo.processInfo.environment["SERENITY_EXPECT_TASK"], !expected.isEmpty {
      let row = app.staticTexts.matching(NSPredicate(format: "label CONTAINS %@", expected)).firstMatch
      var found = row.waitForExistence(timeout: 5)
      for _ in 0..<6 where !found {
        tab("Today")
        tab("Tasks")
        found = row.waitForExistence(timeout: 10)
      }
      print("SERENITY_EXPECT_TASK found=\(found): \(expected)")
      XCTAssertTrue(found, "task from the other device never arrived: \(expected)")
      shot(found ? "synced-task-found" : "synced-task-missing")
    }
    tab("Goals")
    shot("goals")
    tab("Journal")
    shot("journal")
    tab("Today")

    let stamp = ISO8601DateFormatter().string(from: Date())
    let title = "Sync check \(stamp)"
    print("SERENITY_TOUR_TASK: \(title)")
    if tap(app.buttons["Capture: tap to type, hold to talk"].firstMatch, "capture button") {
      let field = app.textFields["Type a task, a note, a check-in…"].firstMatch
      if field.waitForExistence(timeout: 8) {
        field.tap()
        field.typeText(title)
        shot("capture-typed")
        tap(app.buttons["Sort what I typed"].firstMatch, "sort button")
        let save = app.buttons.matching(NSPredicate(format: "label BEGINSWITH 'Save'")).firstMatch
        if save.waitForExistence(timeout: 30) {
          shot("capture-review")
          save.tap()
          sleep(2)
          shot("after-capture")
        } else {
          XCTFail("no Save in capture review")
          shot("capture-review-missing")
        }
      } else {
        XCTFail("no capture text field")
        shot("capture-sheet")
      }
    }

    tab("Tasks")
    shot("tasks-after-capture")
    tab("Today")

    if tap(app.buttons["Start focus"].firstMatch, "Start focus", timeout: 6) {
      sleep(1)
      shot("focus-start-sheet")
      if tap(app.buttons["Start"].firstMatch, "Start", timeout: 6) {
        sleep(2)
        shot("focus-running")
        if tap(app.buttons["Pause focus"].firstMatch, "Pause focus", timeout: 6) {
          sleep(1)
          shot("focus-paused")
          tap(app.buttons["Resume focus"].firstMatch, "Resume focus", timeout: 6)
        }
      }
    }
    shot("end")
  }
}
