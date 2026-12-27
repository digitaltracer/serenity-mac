import SwiftUI
import XCTest
@testable import SerenityMac

@MainActor
final class LandscapeTests: XCTestCase {
  private let layout = LandscapeLayout(width: 414, height: 896)

  private func stage() -> LandscapeStage {
    let stage = LandscapeStage()
    stage.place(layout, theme: .trueBlack)
    stage.setHill { _ in 0.1 }
    stage.setHour(13.333)
    return stage
  }

  func testTheHorizonLeavesRoomForTheHillUnderTheFigure() {
    XCTAssertEqual(LandscapeLayout.horizon(height: 956, textBottom: 217), 396)
    XCTAssertEqual(LandscapeLayout.horizon(height: 667, textBottom: 183), 316)
    XCTAssertEqual(LandscapeLayout.u(hour: 7), 0)
    XCTAssertEqual(LandscapeLayout.hour(u: layout.u(layout.x(0.4))), LandscapeLayout.hour(u: 0.4), accuracy: 1e-9)
  }

  func testNothingMovesWhenNothingChanges() {
    let stage = stage()
    XCTAssertFalse(stage.isMoving)
    stage.setHill { _ in 0.1 }
    XCTAssertFalse(stage.isMoving, "the same day again must not start a movement")
    stage.tick(13.35)
    XCTAssertFalse(stage.isMoving, "the minute draws one picture")
  }

  func testTheHillSettlesAndThenStops() {
    let stage = stage()
    stage.setHill { _ in 1 }
    XCTAssertTrue(stage.isMoving)
    stage.advance(to: CACurrentMediaTime() + 0.4)
    XCTAssertGreaterThan(stage.state.hill[50], 0.5)
    stage.advance(to: CACurrentMediaTime() + 2)
    XCTAssertEqual(stage.state.hill[50], 1, accuracy: 1e-9)
    XCTAssertFalse(stage.isMoving)
  }

  func testTheMinuteDoesNotInterruptASunOnItsWay() {
    let stage = stage()
    stage.open(atHour: 13.333)
    stage.tick(13.35)
    XCTAssertTrue(stage.isMoving)
    XCTAssertEqual(stage.state.rise, 0)
    stage.setHour(18)
    XCTAssertEqual(stage.state.rise, 1, "a finger on the hill ends the opening")
    XCTAssertFalse(stage.isMoving)
  }

  func testReduceMotionChangesAtOnce() {
    let stage = stage()
    stage.reduceMotion = true
    stage.setHill { _ in 1 }
    stage.open(atHour: 9)
    stage.focus(true)
    stage.light(0.2...0.3)
    XCTAssertFalse(stage.isMoving)
    XCTAssertEqual(stage.state.hour, 9)
    XCTAssertEqual(stage.state.depth, 1)
    XCTAssertEqual(stage.state.litAmount, 1)
    stage.light(nil)
    XCTAssertNil(stage.state.lit)
  }

  func testTextOnTheSkyFollowsTheLight() {
    XCTAssertTrue(LandscapeLight.takesDarkText(LandscapeState(hour: 13), .light))
    XCTAssertFalse(LandscapeLight.takesDarkText(LandscapeState(hour: 22), .light))
    XCTAssertFalse(LandscapeLight.takesDarkText(LandscapeState(hour: 13), .trueBlack))
    XCTAssertFalse(LandscapeLight.takesDarkText(LandscapeState(hour: 13), .midnight))
  }

  func testTheSkyIsDarkAfterMidnight() {
    XCTAssertEqual(LandscapeLight.sky(1).top, LandscapeLight.sky(23.5).top)
  }

  func testTheFigureSaysHoursAndMinutes() {
    XCTAssertEqual(LandscapeFigure.pieces(minutes: 100), [.init(number: "1", unit: "h"), .init(number: "40", unit: "min")])
    XCTAssertEqual(LandscapeFigure.pieces(minutes: 120), [.init(number: "2", unit: "h")])
    XCTAssertEqual(LandscapeFigure.pieces(minutes: 0), [.init(number: "0", unit: "min")])
  }

  /// The back with the front laid over it is the whole picture, so a body can stand between them.
  func testTheTwoLayersMakeOnePicture() throws {
    guard let gpu = LandscapeGPU.shared else { throw XCTSkip("No graphics chip") }
    let state = LandscapeState(hill: (0..<layout.samples).map { 0.6 + 0.5 * sin(Double($0) / 20) }, hour: 15, lit: 0.4...0.6, litAmount: 1)
    func draw(_ parts: [LandscapeGPU.Part]) throws -> [UInt8] {
      var bytes = [UInt8](repeating: 0, count: 414 * 896 * 4)
      let context = try XCTUnwrap(CGContext(data: &bytes, width: 414, height: 896, bitsPerComponent: 8, bytesPerRow: 414 * 4, space: CGColorSpace(name: CGColorSpace.sRGB)!, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue))
      for part in parts { context.draw(try XCTUnwrap(gpu.image(state, layout: layout, theme: .trueBlack, pixels: 1, part: part)), in: CGRect(x: 0, y: 0, width: 414, height: 896)) }
      return bytes
    }
    let whole = try draw([.whole]), layers = try draw([.back, .front])
    XCTAssertLessThanOrEqual(zip(whole, layers).map { abs(Int($0) - Int($1)) }.max() ?? 255, 2)
    XCTAssertGreaterThan(Set(whole).count, 40, "an empty picture would pass too")
  }
}
