import SwiftUI
#if os(macOS)
import AppKit
typealias SerenityNativeColor = NSColor
#elseif os(iOS)
import UIKit
typealias SerenityNativeColor = UIColor
#endif

enum SerenityDarkStyle: Hashable {
  case midnight
  case trueBlack
}

enum SerenityUI {
  // Read by the dynamic colors at resolve time; the app root re-identifies its view tree when this changes.
  nonisolated(unsafe) static var darkStyle: SerenityDarkStyle = .midnight

  private static func dynamicNativeColor(
    light: (CGFloat, CGFloat, CGFloat, CGFloat),
    dark: KeyPath<SerenityDarkPalette, SerenityNativeColor>
  ) -> SerenityNativeColor {
    let resolveDark = { SerenityDarkPalette.current[keyPath: dark] }
#if os(macOS)
    return NSColor(name: nil) { appearance in
      let bestMatch = appearance.bestMatch(from: [.darkAqua, .vibrantDark, .aqua, .vibrantLight])
      if bestMatch == .darkAqua || bestMatch == .vibrantDark {
        return resolveDark()
      }
      return NSColor(
        srgbRed: light.0,
        green: light.1,
        blue: light.2,
        alpha: light.3
      )
    }
#else
    return SerenityNativeColor { traits in
      if traits.userInterfaceStyle == .dark {
        return resolveDark()
      }
      return SerenityNativeColor(
        red: light.0,
        green: light.1,
        blue: light.2,
        alpha: light.3
      )
    }
#endif
  }

  private static func dynamicColor(
    light: (CGFloat, CGFloat, CGFloat, CGFloat),
    dark: KeyPath<SerenityDarkPalette, SerenityNativeColor>
  ) -> Color {
    let nativeColor = dynamicNativeColor(light: light, dark: dark)
#if os(macOS)
    return Color(nsColor: nativeColor)
#else
    return Color(uiColor: nativeColor)
#endif
  }

  enum Palette {
    /// Links and accent text; #2A62CC in light keeps 4.5:1 on every light surface.
    static let accent = SerenityUI.dynamicColor(
      light: (0.165, 0.384, 0.800, 1.0),
      dark: \.accent
    )
    /// Filled buttons; #2F6FE0 in light keeps white labels at 4.5:1.
    static let primaryActionBackground = SerenityUI.dynamicColor(
      light: (0.184, 0.435, 0.878, 1.0),
      dark: \.primaryActionBackground
    )
    static let primaryActionForeground = SerenityUI.dynamicColor(
      light: (1.0, 1.0, 1.0, 1.0),
      dark: \.primaryActionForeground
    )
    static let detailAccentGlow = SerenityUI.dynamicColor(
      light: (0.27, 0.52, 0.95, 0.07),
      dark: \.clear
    )
    static let controlGlow = SerenityUI.dynamicColor(
      light: (0.27, 0.52, 0.95, 1.0),
      dark: \.clear
    )
    static let windowBackground = SerenityUI.dynamicColor(
      light: (0.96, 0.97, 0.99, 1.0),
      dark: \.windowBackground
    )
    static let windowBackgroundDepth = SerenityUI.dynamicColor(
      light: (0.93, 0.94, 0.97, 1.0),
      dark: \.windowBackgroundDepth
    )
    static let ambientGlow = SerenityUI.dynamicColor(
      light: (0.45, 0.33, 0.92, 0.015),
      dark: \.clear
    )
    static let sidebarBackground = SerenityUI.dynamicColor(
      light: (0.93, 0.94, 0.97, 1.0),
      dark: \.sidebarBackground
    )
    static let sidebarHeaderBackground = SerenityUI.dynamicColor(
      light: (0.93, 0.94, 0.97, 1.0),
      dark: \.sidebarBackground
    )
    static let panelBackground = SerenityUI.dynamicColor(
      light: (0.97, 0.98, 0.99, 1.0),
      dark: \.panelBackground
    )
    static let panelBackgroundRaised = SerenityUI.dynamicColor(
      light: (0.95, 0.96, 0.98, 1.0),
      dark: \.panelBackgroundRaised
    )
    static let innerCardBackground = SerenityUI.dynamicColor(
      light: (0.93, 0.95, 0.97, 1.0),
      dark: \.panelBackgroundRaised
    )
    static let inputBackground = SerenityUI.dynamicColor(
      light: (0.98, 0.99, 1.00, 1.0),
      dark: \.panelBackgroundRaised
    )
    static let inputBackgroundHover = SerenityUI.dynamicColor(
      light: (0.97, 0.98, 1.00, 1.0),
      dark: \.hoverBackground
    )
    static let border = SerenityUI.dynamicColor(
      light: (0.60, 0.66, 0.76, 0.45),
      dark: \.border
    )
    static let thinBorder = SerenityUI.dynamicColor(
      light: (0.60, 0.66, 0.76, 0.24),
      dark: \.thinBorder
    )
    static let activeItemBackground = SerenityUI.dynamicColor(
      light: (0.79, 0.86, 0.97, 1.0),
      dark: \.activeItemBackground
    )
    static let headerIconBackground = SerenityUI.dynamicColor(
      light: (0.89, 0.92, 0.97, 1.0),
      dark: \.headerIconBackground
    )
    static let textSecondary = SerenityUI.dynamicColor(
      light: (0.31, 0.39, 0.51, 1.0),
      dark: \.textSecondary
    )
    static let textPrimary = SerenityUI.dynamicColor(
      light: (0.14, 0.20, 0.31, 1.0),
      dark: \.textPrimary
    )
    static let textOnInteractiveSurface = SerenityUI.dynamicColor(
      light: (0.14, 0.20, 0.31, 1.0),
      dark: \.textOnInteractiveSurface
    )
    static let quickCaptureTint = SerenityUI.dynamicColor(
      light: (0.49, 0.58, 0.88, 0.10),
      dark: \.quickCaptureTint
    )
    static let highlightStroke = SerenityUI.dynamicColor(
      light: (1.00, 1.00, 1.00, 0.28),
      dark: \.highlightStroke
    )
    /// The halo around the capture card. True Black keeps blue off large areas, so it has none.
    static let captureGlow = SerenityUI.dynamicColor(
      light: (0.27, 0.52, 0.95, 1.0),
      dark: \.captureGlow
    )
    /// The app mark's green, used for routines so habits read apart from tasks and goals.
    static let routineAccent = SerenityUI.dynamicColor(
      light: (0.06, 0.47, 0.34, 1.0),
      dark: \.routineAccent
    )
    /// Something needs you: behind pace, a missed day, a slipping routine.
    static let attention = SerenityUI.dynamicColor(
      light: (0.62, 0.35, 0.04, 1.0),
      dark: \.attention
    )
    /// Past its date. #C0342B in light keeps 4.5:1 on every light surface.
    static let overdue = SerenityUI.dynamicColor(
      light: (0.753, 0.204, 0.169, 1.0),
      dark: \.overdue
    )
  }

  enum Typography {
    static var fontScale: CGFloat { SerenityScreenMetrics.fontScale }

    static let pageTitle = scaledSystem(size: 28, weight: .semibold)
    static let pageSubtitle = scaledSystem(size: 17, weight: .regular)
    static let sectionTitle = scaledSystem(size: 19, weight: .semibold)
    static let cardTitle = scaledSystem(size: 22, weight: .semibold)
    static let bodyLarge = scaledSystem(size: 16, weight: .regular)
    static let body = scaledSystem(size: 15, weight: .regular)
    static let bodyMedium = scaledSystem(size: 14, weight: .medium)
    static let caption = scaledSystem(size: 11, weight: .medium)

    static func scaledSystem(size: CGFloat, weight: Font.Weight = .regular, design: Font.Design = .default) -> Font {
      .system(size: scaledSize(size), weight: weight, design: design)
    }

    static func scaledSize(_ size: CGFloat) -> CGFloat {
      size * fontScale
    }
  }
}

fileprivate struct SerenityDarkPalette {
  let sidebarBackground: SerenityNativeColor
  let windowBackgroundDepth: SerenityNativeColor
  let windowBackground: SerenityNativeColor
  let panelBackground: SerenityNativeColor
  let panelBackgroundRaised: SerenityNativeColor
  let hoverBackground: SerenityNativeColor
  let border: SerenityNativeColor
  let thinBorder: SerenityNativeColor
  let highlightStroke: SerenityNativeColor
  let accent: SerenityNativeColor
  let primaryActionBackground: SerenityNativeColor
  let primaryActionForeground: SerenityNativeColor
  let activeItemBackground: SerenityNativeColor
  let headerIconBackground: SerenityNativeColor
  let quickCaptureTint: SerenityNativeColor
  let textPrimary: SerenityNativeColor
  let textSecondary: SerenityNativeColor
  let textOnInteractiveSurface: SerenityNativeColor
  let routineAccent: SerenityNativeColor
  let attention: SerenityNativeColor
  let overdue: SerenityNativeColor
  let captureGlow: SerenityNativeColor
  var clear: SerenityNativeColor { .clear }

  static var current: SerenityDarkPalette {
    SerenityUI.darkStyle == .trueBlack ? trueBlack : midnight
  }

  // Blue-tinted near-black; each surface sits a clear step above the one beneath it.
  static let midnight = SerenityDarkPalette(
    sidebarBackground: srgb(10, 12, 17),
    windowBackgroundDepth: srgb(10, 12, 17),
    windowBackground: srgb(14, 17, 23),
    panelBackground: srgb(21, 25, 34),
    panelBackgroundRaised: srgb(27, 32, 43),
    hoverBackground: srgb(34, 40, 54),
    border: white(0.08),
    thinBorder: white(0.06),
    highlightStroke: white(0.05),
    accent: srgb(141, 180, 255),
    primaryActionBackground: srgb(55, 103, 224),
    primaryActionForeground: white(1),
    activeItemBackground: srgb(141, 180, 255, 0.10),
    headerIconBackground: srgb(141, 180, 255, 0.08),
    quickCaptureTint: srgb(141, 180, 255, 0.03),
    textPrimary: srgb(231, 234, 240),
    textSecondary: srgb(163, 171, 186),
    textOnInteractiveSurface: srgb(242, 244, 248),
    routineAccent: srgb(27, 156, 116),
    attention: srgb(240, 184, 102),
    overdue: srgb(255, 105, 97),
    captureGlow: srgb(141, 180, 255)
  )

  // Pure black for OLED; neutral greys, and blue kept to small accents only.
  static let trueBlack = SerenityDarkPalette(
    sidebarBackground: srgb(0, 0, 0),
    windowBackgroundDepth: srgb(0, 0, 0),
    windowBackground: srgb(0, 0, 0),
    panelBackground: srgb(13, 13, 13),
    panelBackgroundRaised: srgb(23, 23, 23),
    hoverBackground: srgb(31, 31, 31),
    border: white(0.10),
    thinBorder: white(0.08),
    highlightStroke: white(0.06),
    accent: srgb(141, 180, 255),
    primaryActionBackground: srgb(237, 237, 237),
    primaryActionForeground: srgb(0, 0, 0),
    activeItemBackground: white(0.10),
    headerIconBackground: white(0.07),
    quickCaptureTint: white(0.02),
    textPrimary: srgb(237, 237, 237),
    textSecondary: srgb(163, 163, 163),
    textOnInteractiveSurface: srgb(245, 245, 245),
    routineAccent: srgb(27, 156, 116),
    attention: srgb(240, 184, 102),
    overdue: srgb(255, 105, 97),
    captureGlow: .clear
  )

  private static func srgb(
    _ red: CGFloat,
    _ green: CGFloat,
    _ blue: CGFloat,
    _ alpha: CGFloat = 1
  ) -> SerenityNativeColor {
#if os(macOS)
    NSColor(srgbRed: red / 255, green: green / 255, blue: blue / 255, alpha: alpha)
#else
    UIColor(red: red / 255, green: green / 255, blue: blue / 255, alpha: alpha)
#endif
  }

  private static func white(_ alpha: CGFloat) -> SerenityNativeColor {
    srgb(255, 255, 255, alpha)
  }
}

enum SerenityScreenMetrics {
  static let smallScreenFontScale: CGFloat = 0.85

  static var fontScale: CGFloat {
    screenDiagonalInches.map { $0 < 15 ? smallScreenFontScale : 1.0 } ?? 1.0
  }

  private static var screenDiagonalInches: CGFloat? {
#if os(macOS)
    guard
      let screen = NSScreen.main,
      let displayID = screen.deviceDescription[NSDeviceDescriptionKey("NSScreenNumber")] as? CGDirectDisplayID
    else {
      return nil
    }

    let size = CGDisplayScreenSize(displayID)
    guard size.width > 0, size.height > 0 else { return nil }
    return hypot(size.width, size.height) / 25.4
#else
    // iOS leaves scaling entirely to Dynamic Type. Reporting a diagonal here
    // shrank every phone to the small-laptop scale before Dynamic Type ran.
    return nil
#endif
  }
}

/// True on an iPhone-sized surface. `SerenityAppScene` resolves it from the
/// horizontal size class, so regular-width iPad and macOS both read `false`.
private struct SerenityCompactLayoutKey: EnvironmentKey {
  static let defaultValue = false
}

extension EnvironmentValues {
  var serenityCompactLayout: Bool {
    get { self[SerenityCompactLayoutKey.self] }
    set { self[SerenityCompactLayoutKey.self] = newValue }
  }
}

enum SerenityTouchMetrics {
  /// The HIG minimum. Controls sized for a pointer are raised to it on a phone.
  static let minimumTarget: CGFloat = 44
}

typealias SerenityPalette = SerenityUI.Palette
typealias SerenityType = SerenityUI.Typography

struct SerenityPrimaryButtonStyle: ButtonStyle {
  @Environment(\.isEnabled) private var isEnabled
  @Environment(\.serenityCompactLayout) private var compactLayout

  private var fillOpacity: CGFloat {
    guard isEnabled else { return 0.35 }
    return 1
  }

  func makeBody(configuration: Configuration) -> some View {
    configuration.label
      .font(SerenityType.bodyMedium)
      .padding(.horizontal, 12)
      .padding(.vertical, 7)
      .foregroundStyle(SerenityPalette.primaryActionForeground.opacity(isEnabled ? 1 : 0.5))
      .frame(minHeight: compactLayout ? SerenityTouchMetrics.minimumTarget : 0)
      .background(
        RoundedRectangle(cornerRadius: 10, style: .continuous)
          .fill(
            SerenityPalette.primaryActionBackground
              .opacity(configuration.isPressed && isEnabled ? 0.78 : fillOpacity)
          )
      )
      .overlay(
        RoundedRectangle(cornerRadius: 10, style: .continuous)
          .stroke(SerenityPalette.primaryActionBackground.opacity(isEnabled ? 0.65 : 0.25), lineWidth: 1)
      )
      .scaleEffect(configuration.isPressed && isEnabled ? 0.99 : 1)
      .animation(.easeOut(duration: 0.12), value: configuration.isPressed)
  }
}

struct SerenitySecondaryButtonStyle: ButtonStyle {
  @Environment(\.serenityCompactLayout) private var compactLayout

  func makeBody(configuration: Configuration) -> some View {
    configuration.label
      .font(SerenityType.bodyMedium)
      .padding(.horizontal, 12)
      .padding(.vertical, 7)
      .foregroundStyle(SerenityPalette.textPrimary)
      .frame(minHeight: compactLayout ? SerenityTouchMetrics.minimumTarget : 0)
      .background(
        RoundedRectangle(cornerRadius: 10, style: .continuous)
          .fill(SerenityPalette.panelBackgroundRaised.opacity(configuration.isPressed ? 0.72 : 1))
      )
      .overlay(
        RoundedRectangle(cornerRadius: 10, style: .continuous)
          .stroke(SerenityPalette.thinBorder, lineWidth: 1)
      )
      .scaleEffect(configuration.isPressed ? 0.99 : 1)
      .animation(.easeOut(duration: 0.12), value: configuration.isPressed)
  }
}

/// Completion box; the enclosing button carries the accessibility label. Tasks use the square,
/// routines the green circle, so the two never read as the same kind of thing.
struct SerenityCheckbox: View {
  enum Style {
    case task
    case routine
  }

  let isOn: Bool
  var size: CGFloat = 18
  var style: Style = .task

  @State private var hovering = false

  var body: some View {
    let side = SerenityType.scaledSize(size)
    let shape = RoundedRectangle(cornerRadius: style == .routine ? side / 2 : side * 0.28, style: .continuous)
    let fill = style == .routine ? SerenityPalette.routineAccent : SerenityPalette.textPrimary

    ZStack {
      shape.fill(isOn ? fill : Color.clear)
      shape.strokeBorder(
        isOn ? fill : SerenityPalette.textSecondary.opacity(hovering ? 1 : 0.7),
        lineWidth: 1.5
      )
      Image(systemName: "checkmark")
        .font(.system(size: side * 0.58, weight: .bold))
        .foregroundStyle(SerenityPalette.windowBackground)
        .scaleEffect(isOn ? 1 : 0.4)
        .opacity(isOn ? 1 : 0)
    }
    .frame(width: side, height: side)
    .contentShape(shape)
    .onHover { hovering = $0 }
    .animation(.easeOut(duration: 0.15), value: isOn)
    .animation(.easeOut(duration: 0.12), value: hovering)
    .accessibilityHidden(true)
  }
}

struct SerenityPillButtonStyle: ButtonStyle {
  let selected: Bool

  @Environment(\.serenityCompactLayout) private var compactLayout

  func makeBody(configuration: Configuration) -> some View {
    configuration.label
      .font(SerenityType.bodyMedium)
      .padding(.horizontal, 16)
      .padding(.vertical, 8)
      .foregroundStyle(selected ? SerenityPalette.textOnInteractiveSurface : SerenityPalette.textSecondary)
      .frame(minHeight: compactLayout ? SerenityTouchMetrics.minimumTarget : 0)
      .background(
        RoundedRectangle(cornerRadius: 12, style: .continuous)
          .fill(selected ? SerenityPalette.activeItemBackground.opacity(configuration.isPressed ? 0.72 : 1) : SerenityPalette.panelBackgroundRaised.opacity(configuration.isPressed ? 0.75 : 1))
      )
      .overlay(
        RoundedRectangle(cornerRadius: 12, style: .continuous)
          .stroke(selected ? SerenityPalette.border : SerenityPalette.thinBorder, lineWidth: 1)
      )
      .scaleEffect(configuration.isPressed ? 0.99 : 1)
      .animation(.easeOut(duration: 0.12), value: configuration.isPressed)
  }
}

/// Due dates read as distances, not calendar coordinates — "Tomorrow" beats
/// "12/5/2026" for the one question a task list has to answer.
enum SerenityDateText {
  static func due(
    _ date: Date, now: Date = Date(), calendar: Calendar = .current, locale: Locale = .autoupdatingCurrent
  ) -> String {
    let day = calendar.startOfDay(for: date)
    let today = calendar.startOfDay(for: now)
    let dayDelta = calendar.dateComponents([.day], from: today, to: day).day ?? 0

    switch dayDelta {
    case 0:
      return "Today"
    case 1:
      return "Tomorrow"
    case -1:
      return "Yesterday"
    case 2...6:
      return date.formatted(.dateTime.weekday(.wide).locale(locale))
    case -6...(-2):
      return "Overdue · \(date.formatted(.dateTime.weekday(.abbreviated).locale(locale)))"
    default:
      let sameYear = calendar.component(.year, from: day) == calendar.component(.year, from: today)
      let stamp = sameYear
        ? date.formatted(.dateTime.month(.abbreviated).day().locale(locale))
        : date.formatted(.dateTime.month(.abbreviated).day().year().locale(locale))
      return dayDelta < 0 ? "Overdue · \(stamp)" : stamp
    }
  }

  /// Log entries read as elapsed time — how long ago you wrote it, not the
  /// calendar coordinate. Distinct from `due`, which prefixes "Overdue" for
  /// dates in the past; history is always in the past and that would be noise.
  static func elapsed(_ date: Date, now: Date = Date(), calendar: Calendar = .current) -> String {
    let seconds = now.timeIntervalSince(date)
    let clock = date.formatted(date: .omitted, time: .shortened)

    if seconds < 60 {
      return "Just now"
    }
    if seconds < 3600 {
      return "\(Int(seconds / 60))m ago"
    }
    if seconds < 6 * 3600 {
      return "\(Int(seconds / 3600))h ago"
    }

    let day = calendar.startOfDay(for: date)
    let today = calendar.startOfDay(for: now)
    let dayDelta = calendar.dateComponents([.day], from: day, to: today).day ?? 0

    switch dayDelta {
    case ..<0:
      return "\(date.formatted(.dateTime.day().month(.abbreviated))) · \(clock)"
    case 0:
      return "Today · \(clock)"
    case 1:
      return "Yesterday · \(clock)"
    case 2...6:
      return "\(dayDelta) days ago"
    default:
      let sameYear = calendar.component(.year, from: day) == calendar.component(.year, from: today)
      return sameYear
        ? date.formatted(.dateTime.day().month(.abbreviated))
        : date.formatted(.dateTime.day().month(.abbreviated).year())
    }
  }

  /// Appends a time only when the due date carries one, so a date-only task
  /// does not claim to be due at midnight.
  static func dueWithTime(_ date: Date, now: Date = Date(), calendar: Calendar = .current) -> String {
    let label = due(date, now: now, calendar: calendar)
    let time = calendar.dateComponents([.hour, .minute], from: date)
    guard (time.hour ?? 0) != 0 || (time.minute ?? 0) != 0 else { return label }
    return "\(label) · \(date.formatted(date: .omitted, time: .shortened))"
  }
}

struct SerenityFlowLayout: Layout {
  var spacing: CGFloat = 6

  func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
    let maxWidth = proposal.width ?? .infinity
    var x: CGFloat = 0
    var y: CGFloat = 0
    var rowHeight: CGFloat = 0

    for subview in subviews {
      let size = subview.sizeThatFits(.unspecified)
      if x + size.width > maxWidth && x > 0 {
        x = 0
        y += rowHeight + spacing
        rowHeight = 0
      }
      x += size.width + spacing
      rowHeight = max(rowHeight, size.height)
    }

    let resolvedWidth = maxWidth.isFinite ? maxWidth : x
    return CGSize(width: resolvedWidth, height: y + rowHeight)
  }

  func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
    var x: CGFloat = bounds.minX
    var y: CGFloat = bounds.minY
    var rowHeight: CGFloat = 0

    for subview in subviews {
      let size = subview.sizeThatFits(.unspecified)
      if x + size.width > bounds.maxX && x > bounds.minX {
        x = bounds.minX
        y += rowHeight + spacing
        rowHeight = 0
      }
      subview.place(at: CGPoint(x: x, y: y), proposal: ProposedViewSize(size))
      x += size.width + spacing
      rowHeight = max(rowHeight, size.height)
    }
  }
}

struct SerenityInputFieldModifier: ViewModifier {
  @State private var hovered = false

  func body(content: Content) -> some View {
    content
      .font(SerenityType.body)
      .padding(.horizontal, 12)
      .padding(.vertical, 10)
      .background(
        RoundedRectangle(cornerRadius: 12, style: .continuous)
          .fill(hovered ? SerenityPalette.inputBackgroundHover : SerenityPalette.inputBackground)
      )
      .overlay(
        RoundedRectangle(cornerRadius: 12, style: .continuous)
          .stroke(hovered ? SerenityPalette.border : SerenityPalette.thinBorder, lineWidth: 1)
      )
      .overlay(
        RoundedRectangle(cornerRadius: 12, style: .continuous)
          .stroke(SerenityPalette.highlightStroke, lineWidth: 1)
      )
      .shadow(color: SerenityPalette.controlGlow.opacity(hovered ? 0.12 : 0.06), radius: hovered ? 8 : 5, x: 0, y: 1)
      .animation(.easeOut(duration: 0.16), value: hovered)
      .onHover { isHovering in
        hovered = isHovering
      }
  }
}

struct SerenityTextAreaModifier: ViewModifier {
  let minHeight: CGFloat
  @State private var hovered = false

  func body(content: Content) -> some View {
    content
      .font(SerenityType.body)
      .scrollContentBackground(.hidden)
      .padding(8)
      .frame(minHeight: minHeight)
      .background(
        RoundedRectangle(cornerRadius: 14, style: .continuous)
          .fill(hovered ? SerenityPalette.inputBackgroundHover : SerenityPalette.inputBackground)
      )
      .overlay(
        RoundedRectangle(cornerRadius: 14, style: .continuous)
          .stroke(hovered ? SerenityPalette.border : SerenityPalette.thinBorder, lineWidth: 1)
      )
      .overlay(
        RoundedRectangle(cornerRadius: 14, style: .continuous)
          .stroke(SerenityPalette.highlightStroke, lineWidth: 1)
      )
      .shadow(color: SerenityPalette.controlGlow.opacity(hovered ? 0.12 : 0.06), radius: hovered ? 8 : 5, x: 0, y: 1)
      .animation(.easeOut(duration: 0.16), value: hovered)
      .onHover { isHovering in
        hovered = isHovering
      }
  }
}

extension View {
  func serenityInputField() -> some View {
    modifier(SerenityInputFieldModifier())
  }

  func serenityPanel(cornerRadius: CGFloat = 16) -> some View {
    background(SerenityPalette.panelBackground, in: RoundedRectangle(cornerRadius: cornerRadius, style: .continuous))
      .overlay(
        RoundedRectangle(cornerRadius: cornerRadius, style: .continuous)
          .stroke(SerenityPalette.border, lineWidth: 1)
      )
  }

  func serenityTextArea(minHeight: CGFloat = 120) -> some View {
    modifier(SerenityTextAreaModifier(minHeight: minHeight))
  }
}

#if os(iOS)
struct SerenitySwipeAction: Identifiable {
  let id: String
  let title: String
  let systemImage: String
  let tint: Color
  let action: () -> Void

  init(id: String, title: String, systemImage: String, tint: Color, action: @escaping () -> Void) {
    self.id = id
    self.title = title
    self.systemImage = systemImage
    self.tint = tint
    self.action = action
  }
}

/// Swipe-to-act for rows that live in a `LazyVStack` rather than a `List`,
/// where `.swipeActions` is unavailable. The task list is one rounded container
/// by design, which a `List` cannot reproduce, so the gesture is hand-rolled.
private struct SerenitySwipeActionsModifier: ViewModifier {
  let rowID: String
  let actions: [SerenitySwipeAction]
  @Binding var openRowID: String?

  @State private var translation: CGFloat = 0

  private static let actionWidth: CGFloat = 76

  private var revealWidth: CGFloat {
    CGFloat(actions.count) * Self.actionWidth
  }

  private var isOpen: Bool {
    openRowID == rowID
  }

  private var offset: CGFloat {
    min(0, max(-revealWidth, (isOpen ? -revealWidth : 0) + translation))
  }

  func body(content: Content) -> some View {
    ZStack(alignment: .trailing) {
      HStack(spacing: 0) {
        ForEach(actions) { action in
          Button {
            withAnimation(.easeOut(duration: 0.18)) {
              translation = 0
              openRowID = nil
            }
            action.action()
          } label: {
            VStack(spacing: 4) {
              Image(systemName: action.systemImage)
                .font(SerenityType.scaledSystem(size: 17, weight: .semibold))
              Text(action.title)
                .font(SerenityType.caption)
            }
            .frame(width: Self.actionWidth)
            .frame(maxHeight: .infinity)
            .foregroundStyle(Color.white)
            .background(action.tint)
            .contentShape(Rectangle())
          }
          .buttonStyle(.plain)
          .accessibilityLabel(action.title)
        }
      }
      .frame(width: revealWidth)
      .opacity(offset < -0.5 ? 1 : 0)

      content
        .background(SerenityPalette.panelBackground)
        .offset(x: offset)
        .simultaneousGesture(dragGesture)
    }
    .clipped()
    .onChange(of: openRowID) { _, newValue in
      guard newValue != rowID, translation != 0 else { return }
      translation = 0
    }
  }

  private var dragGesture: some Gesture {
    DragGesture(minimumDistance: 18, coordinateSpace: .local)
      .onChanged { value in
        // Vertical intent belongs to the scroll view.
        guard abs(value.translation.width) > abs(value.translation.height) else { return }
        translation = value.translation.width
      }
      .onEnded { value in
        let settled = (isOpen ? -revealWidth : 0) + value.predictedEndTranslation.width
        withAnimation(.easeOut(duration: 0.2)) {
          translation = 0
          if settled < -revealWidth / 2 {
            openRowID = rowID
          } else if isOpen {
            openRowID = nil
          }
        }
      }
  }
}

extension View {
  func serenitySwipeActions(
    rowID: String,
    openRowID: Binding<String?>,
    actions: [SerenitySwipeAction]
  ) -> some View {
    modifier(SerenitySwipeActionsModifier(rowID: rowID, actions: actions, openRowID: openRowID))
  }
}
#endif

/// iOS 26's switch reads large in a phone layout, so the phone draws it at 80%; the Mac keeps the system switch.
struct SerenityCompactSwitchStyle: ToggleStyle {
  static let scale: CGFloat = 0.8

  func makeBody(configuration: Configuration) -> some View {
    LabeledContent {
      Toggle(isOn: configuration.$isOn) { configuration.label }
        .labelsHidden()
        .toggleStyle(.switch)
        .scaleEffect(Self.scale, anchor: .trailing)
    } label: {
      configuration.label
    }
  }
}

extension View {
  func serenitySwitch() -> some View {
#if os(iOS)
    toggleStyle(SerenityCompactSwitchStyle())
#else
    toggleStyle(.switch)
#endif
  }
}
