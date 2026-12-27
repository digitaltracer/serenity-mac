import SwiftUI
import WidgetKit

// The widget has its own process, without the app's design system. `SerenityLook` asks only for this.
enum SerenityDarkStyle: Hashable { case midnight, trueBlack }
enum SerenityUI { nonisolated(unsafe) static var darkStyle = SerenityDarkStyle.midnight }

typealias WidgetColours = SerenityLook.Phone

enum WidgetText {
  static let figure = SerenityLook.TextStyle(size: 36, weight: .light, tracking: -0.04, scalesWith: .title, growth: 1.15)
  static let unit = SerenityLook.TextStyle(size: 15, tracking: -0.02, scalesWith: .footnote, growth: 1.15)
  static let name = SerenityLook.TextStyle(size: 15, weight: .medium, tracking: -0.012, scalesWith: .subheadline, growth: 1.25)
  static let row = SerenityLook.TextStyle(size: 15, tracking: -0.01, scalesWith: .subheadline, growth: 1.25)
  static let note = SerenityLook.TextStyle(size: 13, scalesWith: .footnote, growth: 1.25)
  static let button = SerenityLook.TextStyle(size: 14, weight: .medium, scalesWith: .footnote, growth: 1.2)
  static let time = SerenityLook.TextStyle(face: .mono, size: 12, tracking: -0.05, scalesWith: .caption, growth: 1.2)
}

/// The app's theme behind a widget: its own when one is chosen, the system's when not.
struct WidgetGround: ViewModifier {
  let theme: String?
  @Environment(\.colorScheme) private var system

  func body(content: Content) -> some View {
    SerenityUI.darkStyle = theme == "trueBlack" ? .trueBlack : .midnight
    let scheme: ColorScheme = theme == "light" ? .light : theme == "dark" || theme == "trueBlack" ? .dark : system
    return content
      .foregroundStyle(WidgetColours.ink)
      .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
      .containerBackground(for: .widget) { WidgetColours.background.environment(\.colorScheme, scheme) }
      .environment(\.colorScheme, scheme)
  }
}

/// Focus is night, in every theme.
struct WidgetNight: ViewModifier {
  static let sky = LinearGradient(colors: [Color(red: 0.035, green: 0.035, blue: 0.045), Color(red: 0.09, green: 0.075, blue: 0.075)], startPoint: .top, endPoint: .bottom)

  func body(content: Content) -> some View {
    content
      .foregroundStyle(.white)
      .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
      .containerBackground(for: .widget) { Self.sky }
      .environment(\.colorScheme, .dark)
  }
}

/// "1 h 40", with small units.
struct WidgetFigure: View {
  let minutes: Double

  var body: some View {
    let all = max(Int(minutes.rounded()), 0), hours = all / 60, rest = all % 60
    HStack(alignment: .firstTextBaseline, spacing: 3) {
      if hours > 0 {
        Text("\(hours)").look(WidgetText.figure)
        Text("h").look(WidgetText.unit)
      }
      if rest > 0 || hours == 0 {
        Text("\(rest)").look(WidgetText.figure)
        Text("min").look(WidgetText.unit)
      }
    }
    .monospacedDigit()
    .lineLimit(1)
    .minimumScaleFactor(0.7)
    .accessibilityElement(children: .combine)
  }
}

/// The day's hill, warm up to now.
struct WidgetHill: View {
  let day: PhoneWidgetSnapshot.Day
  let now: Date
  var showsDot = false

  var body: some View {
    let along = day.along(now)
    GeometryReader { box in
      let shape = HillShape(heights: day.hill)
      ZStack(alignment: .topLeading) {
        shape.fill(LinearGradient(colors: [WidgetColours.ink.opacity(0.2), WidgetColours.ink.opacity(0.05)], startPoint: .top, endPoint: .bottom))
        shape.fill(LinearGradient(colors: [WidgetColours.sun.opacity(0.75), WidgetColours.sun.opacity(0.12)], startPoint: .top, endPoint: .bottom))
          .mask(alignment: .leading) { Rectangle().frame(width: box.size.width * along) }
          .widgetAccentable()
        if showsDot {
          Circle().fill(WidgetColours.sun).frame(width: 11, height: 11).overlay(Circle().strokeBorder(WidgetColours.background, lineWidth: 2)).padding(-2)
            .position(x: box.size.width * along, y: shape.y(along, in: box.size))
            .widgetAccentable()
        }
      }
    }
    .accessibilityHidden(true)
  }

  struct HillShape: Shape {
    let heights: [Double]

    func y(_ u: Double, in size: CGSize) -> CGFloat {
      guard heights.count > 1 else { return size.height }
      let at = u * Double(heights.count - 1), low = min(Int(at), heights.count - 2), part = at - Double(low)
      let a = heights[max(low - 1, 0)], b = heights[low], c = heights[low + 1], d = heights[min(low + 2, heights.count - 1)]
      let height = b + 0.5 * part * (c - a + part * (2 * a - 5 * b + 4 * c - d + part * (3 * (b - c) + d - a)))
      return size.height * (1 - CGFloat(min(max(height / 2.2, 0.03), 1)))
    }

    func path(in rect: CGRect) -> Path {
      var path = Path()
      path.move(to: CGPoint(x: rect.minX, y: rect.maxY))
      for x in stride(from: 0, through: rect.width, by: 2) { path.addLine(to: CGPoint(x: rect.minX + x, y: rect.minY + y(x / max(rect.width, 1), in: rect.size))) }
      path.addLine(to: CGPoint(x: rect.maxX, y: rect.maxY))
      path.closeSubpath()
      return path
    }
  }
}

/// The warm round button of the app.
struct WidgetMicrophone: View {
  let size: CGFloat

  var body: some View {
    Circle()
      .fill(LinearGradient(colors: [Color(red: 0.953, green: 0.604, blue: 0.388), Color(red: 0.875, green: 0.416, blue: 0.208)], startPoint: UnitPoint(x: 0.33, y: 0), endPoint: UnitPoint(x: 0.67, y: 1)))
      .overlay(SerenityIconView(.microphone, size: size * 0.42).foregroundStyle(.white))
      .frame(width: size, height: size)
      .widgetAccentable()
  }
}

/// The ring of a row, and its tick.
struct WidgetRing: View {
  let isDone: Bool

  var body: some View {
    ZStack {
      Circle().fill(isDone ? WidgetColours.ink : .clear)
      Circle().strokeBorder(isDone ? WidgetColours.ink : WidgetColours.ink.opacity(0.48), lineWidth: 1.5)
      if isDone { SerenityIconView(.tick, size: 17, line: 2.4).foregroundStyle(WidgetColours.background).blendMode(.destinationOut) }
    }
    .compositingGroup()
    .frame(width: 20, height: 20)
    .widgetAccentable(isDone)
  }
}

/// A pill to press.
struct WidgetPill: ViewModifier {
  var isMain = false
  var isNight = false
  var height: CGFloat = 34

  func body(content: Content) -> some View {
    content
      .look(WidgetText.button)
      .lineLimit(1)
      .minimumScaleFactor(0.8)
      .foregroundStyle(isMain ? Color(red: 0.098, green: 0.094, blue: 0.086) : isNight ? .white : WidgetColours.ink)
      .frame(maxWidth: .infinity, minHeight: height)
      .background(isMain ? Color(red: 0.965, green: 0.957, blue: 0.937) : isNight ? .white.opacity(0.16) : WidgetColours.ink.opacity(0.09), in: Capsule())
  }
}
