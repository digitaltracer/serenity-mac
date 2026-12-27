import XCTest
@testable import SerenityMac

final class SerenityLookTests: XCTestCase {
  private func luminance(_ c: SerenityLook.RGBA) -> Double {
    func linear(_ v: Double) -> Double { v <= 0.03928 ? v / 12.92 : pow((v + 0.055) / 1.055, 2.4) }
    return 0.2126 * linear(c.red) + 0.7152 * linear(c.green) + 0.0722 * linear(c.blue)
  }

  private func contrast(_ a: SerenityLook.RGBA, _ b: SerenityLook.RGBA) -> Double {
    let x = luminance(a), y = luminance(b)
    return (max(x, y) + 0.05) / (min(x, y) + 0.05)
  }

  func testTextReadsOnEverySurface() {
    typealias P = SerenityLook.Phone
    typealias D = SerenityLook.Desk
    let pairs: [(String, SerenityLook.Tone, [SerenityLook.Tone])] = [
      ("phone ink", P.inkTone, [P.backgroundTone, P.cardTone]), ("phone dim", P.dimTone, [P.backgroundTone, P.cardTone]), ("phone late", P.lateTone, [P.backgroundTone, P.cardTone]),
      ("phone bar", P.onBarTone, [P.barTone]),
      ("desk ink", D.inkTone, [D.windowTone, D.panelTone]), ("desk mid", D.midTone, [D.windowTone, D.panelTone]), ("desk late", D.lateTone, [D.panelTone]),
    ]
    for (name, text, surfaces) in pairs {
      for (dark, style) in [(false, SerenityDarkStyle.trueBlack), (true, .trueBlack), (true, .midnight)] {
        for surface in surfaces {
          XCTAssertGreaterThanOrEqual(contrast(text.value(dark: dark, style: style), surface.value(dark: dark, style: style)), 4.5, "\(name), dark \(dark), \(style)")
        }
      }
    }
  }

  func testEveryIconIsDrawnInsideItsField() {
    for icon in SerenityIcon.allCases {
      let box = icon.lines.boundingRect
      XCTAssertTrue(CGRect(x: 1, y: 1, width: 22, height: 22).contains(box), "\(icon.rawValue) \(box)")
      XCTAssertGreaterThan(max(box.width, box.height), 8, icon.rawValue)
    }
  }

  func testPathDataIsReadAsSVGReadsIt() {
    let marks = SVGPath.path("M12 3v2M5 7l1.3 1.3").boundingRect
    XCTAssertEqual(marks.minX, 5, accuracy: 1e-4)
    XCTAssertEqual(marks.maxX, 12, accuracy: 1e-4)
    XCTAssertEqual(marks.maxY, 8.3, accuracy: 1e-4)
    XCTAssertEqual(SVGPath.path("M6 12h.01M18 12h.01").boundingRect.maxX, 18.01, accuracy: 1e-6)
    let half = SVGPath.path("M5.5 11.5a6.5 6.5 0 0 0 13 0").boundingRect
    XCTAssertEqual(half.maxY, 18, accuracy: 0.05)
    XCTAssertEqual(half.minY, 11.5, accuracy: 0.05)
    let ring = SVGPath.path("M19.2 10A7.5 7.5 0 1 1 16.2 5.8").boundingRect
    XCTAssertEqual(ring.width, 15, accuracy: 0.4)
    XCTAssertEqual(ring.height, 15, accuracy: 0.6)
  }
}
