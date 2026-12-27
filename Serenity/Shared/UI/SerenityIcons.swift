import SwiftUI

/// The design's drawn icons, on a 24 by 24 field, in the prototype's own path data.
enum SerenityIcon: String, CaseIterable {
  case today, tasks, plan, routines, goals, journal, standup, review
  case phoneToday, phoneJournal
  case microphone, plus, find, menu, settings
  case back, forward, down, tick, circleTick
  case pen, bin, close, more, focus, tomorrow, repeats, heart
  case camera, message, pin

  fileprivate enum Piece {
    case path(String)
    case filled(String)
    case circle(CGFloat, CGFloat, CGFloat)
    case box(CGRect, CGFloat)
  }

  fileprivate var pieces: [Piece] {
    switch self {
    case .today: [.circle(12, 12, 3.8), .path("M12 3.5v2M12 18.5v2M3.5 12h2M18.5 12h2M6 6l1.4 1.4M16.6 16.6 18 18M18 6l-1.4 1.4M7.4 16.6 6 18")]
    case .tasks: [.path("M4.5 7.5 6 9l2.8-3M4.5 16 6 17.5l2.8-3M12.5 7.5h7M12.5 16h7")]
    case .plan: [.box(CGRect(x: 4, y: 5.5, width: 16, height: 14), 3), .path("M4 10h16M8.5 3.5v3.5M15.5 3.5v3.5")]
    case .routines: [.path("M19.2 10A7.5 7.5 0 1 1 16.2 5.8M16.7 2.9V6.1H13.5M8.9 12.3l2.2 2.2 4-4.5")]
    case .goals: [.circle(12, 12, 8), .circle(12, 12, 3.5)]
    case .journal: [.path("M7 4h10.5v16H7a1.5 1.5 0 0 1-1.5-1.5v-13A1.5 1.5 0 0 1 7 4zM9 4v16")]
    case .standup: [
      .circle(9.8, 4.9, 2.5), .path("M5.3 11.3a4.5 2.7 0 0 1 9 0M9.8 14.5v6M5.6 20.5h8.4"),
      .filled("M2.7 11.9h14.2l-.7 2.3H3.4z"), .path("M15.5 3.2a3.7 3.7 0 0 1 0 3.4M18.4 1.8a7.3 7.3 0 0 1 0 6.2"),
    ]
    case .review: [.path("M3 19.5 10 9l4.3 6.5 2.2-3.2 4.5 7.2zM10 9V3.5l4.2 1.7L10 7")]
    case .phoneToday: [.circle(12, 12, 4), .path("M3 18.5h18M12 3v2M5 7l1.3 1.3M19 7l-1.3 1.3")]
    case .phoneJournal: [.path("M6 4h10.5A1.5 1.5 0 0 1 18 5.5V20H7.5A1.5 1.5 0 0 1 6 18.5zM9.5 8.5h5M9.5 12h3")]
    case .microphone: [.box(CGRect(x: 9, y: 3.5, width: 6, height: 11), 3), .path("M5.5 11.5a6.5 6.5 0 0 0 13 0M12 18v3")]
    case .plus: [.path("M12 5v14M5 12h14")]
    case .find: [.circle(11, 11, 6.5), .path("m16 16 4 4")]
    case .menu: [.path("M5 9h14M9 15h10")]
    case .settings: [.path("M4 8h9M17 8h3M4 16h3M11 16h9"), .circle(15, 8, 2), .circle(9, 16, 2)]
    case .back: [.path("m14.5 6-6 6 6 6")]
    case .forward: [.path("m10 7 5 5-5 5")]
    case .down: [.path("m7 10 5 5 5-5")]
    case .tick: [.path("m6 12.5 4 4 8-9")]
    case .circleTick: [.circle(12, 12, 9.5), .path("m7.8 12.3 2.9 2.9 5.5-6")]
    case .pen: [.path("M5 19l1-4L16 5l3 3L9 18z")]
    case .bin: [.path("M5 7h14M10 7V4.5h4V7M7 7l.8 12.5h8.4L17 7M10.5 10.5v5.5M13.5 10.5v5.5")]
    case .close: [.path("m7 7 10 10M17 7 7 17")]
    case .more: [.path("M6 12h.01M12 12h.01M18 12h.01")]
    case .focus: [.circle(12, 13, 7), .path("M12 9.5V13l2.5 1.5M10 3.5h4")]
    case .tomorrow: [.path("M5 12h13M13 6.5l5.5 5.5-5.5 5.5")]
    case .repeats: [.path("M5 11a7 7 0 0 1 12.2-4L19 9M19 4.5V9h-4.5M19 13a7 7 0 0 1-12.2 4L5 15M5 19.5V15h4.5")]
    case .camera: [.path("M4 8.5h3.5L9 6h6l1.5 2.5H20V18.5H4z"), .circle(12, 13, 3)]
    case .message: [.path("M5 5.5h14v10h-7.5L7.5 19v-3.5H5z")]
    case .pin: [.path("M9 4.500h6M10 4.500v5L7.500 13h9L14 9.500v-5M12 13v6.500")]
    case .heart: [.path("M12 20S4 15 4 9.5A4.2 4.2 0 0 1 12 7.6 4.2 4.2 0 0 1 20 9.5C20 15 12 20 12 20z")]
    }
  }

  fileprivate static let drawn: [SerenityIcon: (lines: Path, fills: Path)] = Dictionary(uniqueKeysWithValues: allCases.map { icon in
    var lines = Path(), fills = Path()
    for piece in icon.pieces {
      switch piece {
      case .path(let data): lines.addPath(SVGPath.path(data))
      case .filled(let data):
        let shape = SVGPath.path(data)
        lines.addPath(shape)
        fills.addPath(shape)
      case .circle(let x, let y, let r): lines.addEllipse(in: CGRect(x: x - r, y: y - r, width: r * 2, height: r * 2))
      case .box(let rect, let r): lines.addRoundedRect(in: rect, cornerSize: CGSize(width: r, height: r), style: .circular)
      }
    }
    return (icon, (lines, fills))
  })

  var lines: Path { Self.drawn[self]!.lines }
}

/// An icon in the current text colour. `line` is in the icon's own 24-point field.
struct SerenityIconView: View {
  let icon: SerenityIcon
  var size: CGFloat = 22
  var line: CGFloat = 1.6

  init(_ icon: SerenityIcon, size: CGFloat = 22, line: CGFloat = 1.6) {
    self.icon = icon
    self.size = size
    self.line = line
  }

  var body: some View {
    let scale = CGAffineTransform(scaleX: size / 24, y: size / 24), drawn = SerenityIcon.drawn[icon]!
    ZStack {
      drawn.fills.applying(scale).fill()
      drawn.lines.applying(scale).stroke(style: StrokeStyle(lineWidth: line * size / 24, lineCap: .round, lineJoin: .round))
    }
    .frame(width: size, height: size)
    .accessibilityHidden(true)
  }
}

/// The part of SVG path data the icons use: M, L, H, V, C, S, A and Z, absolute and relative.
enum SVGPath {
  static func path(_ data: String) -> Path {
    var path = Path(), scan = Scanner(data), command: Character = "M", at = CGPoint.zero, start = CGPoint.zero, control: CGPoint?
    while let next = scan.command(after: command) {
      command = next
      let relative = next.isLowercase, from = relative ? at : .zero
      func point() -> CGPoint? {
        guard let x = scan.number(), let y = scan.number() else { return nil }
        return CGPoint(x: from.x + x, y: from.y + y)
      }
      var curve: CGPoint?
      switch Character(next.lowercased()) {
      case "m":
        guard let p = point() else { return path }
        path.move(to: p)
        (at, start) = (p, p)
        command = relative ? "l" : "L"
      case "l":
        guard let p = point() else { return path }
        path.addLine(to: p)
        at = p
      case "h":
        guard let x = scan.number() else { return path }
        at.x = from.x + x
        path.addLine(to: at)
      case "v":
        guard let y = scan.number() else { return path }
        at.y = from.y + y
        path.addLine(to: at)
      case "c":
        guard let a = point(), let b = point(), let p = point() else { return path }
        path.addCurve(to: p, control1: a, control2: b)
        (at, curve) = (p, b)
      case "s":
        guard let b = point(), let p = point() else { return path }
        path.addCurve(to: p, control1: control.map { CGPoint(x: 2 * at.x - $0.x, y: 2 * at.y - $0.y) } ?? at, control2: b)
        (at, curve) = (p, b)
      case "a":
        guard let rx = scan.number(), let ry = scan.number(), scan.number() != nil, let large = scan.flag(), let sweep = scan.flag(), let p = point() else { return path }
        arc(&path, from: at, to: p, rx: rx, ry: ry, large: large, sweep: sweep)
        at = p
      case "z":
        path.closeSubpath()
        at = start
      default:
        return path
      }
      control = curve
    }
    return path
  }

  /// An unrotated elliptical arc between two points, as SVG defines it.
  private static func arc(_ path: inout Path, from a: CGPoint, to b: CGPoint, rx: CGFloat, ry: CGFloat, large: Bool, sweep: Bool) {
    guard a != b, rx > 0, ry > 0 else { return }
    let x = (a.x - b.x) / 2, y = (a.y - b.y) / 2, fit = max(1, (x * x / (rx * rx) + y * y / (ry * ry)).squareRoot())
    let rx = rx * fit, ry = ry * fit, d = rx * rx * y * y + ry * ry * x * x
    let k = max(0, (rx * rx * ry * ry - d) / d).squareRoot() * (large == sweep ? -1 : 1)
    let cx = k * rx * y / ry, cy = -k * ry * x / rx
    let from = atan2((y - cy) / ry, (x - cx) / rx), to = atan2((-y - cy) / ry, (-x - cx) / rx)
    let place = CGAffineTransform(translationX: cx + (a.x + b.x) / 2, y: cy + (a.y + b.y) / 2).scaledBy(x: rx, y: ry)
    path.addRelativeArc(center: .zero, radius: 1, startAngle: .radians(from), delta: .radians(turn(from, to, sweep)), transform: place)
  }

  private static func turn(_ from: CGFloat, _ to: CGFloat, _ sweep: Bool) -> CGFloat {
    let d = to - from
    return sweep ? (d < 0 ? d + 2 * .pi : d) : (d > 0 ? d - 2 * .pi : d)
  }

  private struct Scanner {
    private let text: [Character]
    private var i = 0

    init(_ text: String) { self.text = Array(text) }

    private mutating func skip() { while i < text.count, text[i] == " " || text[i] == "," { i += 1 } }

    mutating func command(after last: Character) -> Character? {
      skip()
      guard i < text.count else { return nil }
      guard text[i].isLetter else { return last }
      i += 1
      return text[i - 1]
    }

    /// The two flags of an arc may be written without a space after them.
    mutating func flag() -> Bool? {
      skip()
      guard i < text.count, text[i] == "0" || text[i] == "1" else { return nil }
      i += 1
      return text[i - 1] == "1"
    }

    mutating func number() -> CGFloat? {
      skip()
      let first = i
      var dotted = false
      if i < text.count, text[i] == "-" { i += 1 }
      while i < text.count, text[i].isNumber || (text[i] == "." && !dotted) {
        dotted = dotted || text[i] == "."
        i += 1
      }
      return Double(String(text[first..<i])).map { CGFloat($0) }
    }
  }
}
