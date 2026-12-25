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

/// The app's single empty-state treatment. Before this existed each section
/// rolled its own, and the task list got a bare `Text` with nothing around it.
struct SerenityEmptyState<Action: View>: View {
  let icon: String
  let title: String
  let message: String
  let action: Action

  init(icon: String, title: String, message: String, @ViewBuilder action: () -> Action) {
    self.icon = icon
    self.title = title
    self.message = message
    self.action = action()
  }

  var body: some View {
    VStack(spacing: 8) {
      Image(systemName: icon)
        .font(SerenityType.scaledSystem(size: 26, weight: .regular))
        .foregroundStyle(SerenityPalette.textSecondary.opacity(0.7))
      Text(title)
        .font(SerenityType.bodyLarge.weight(.medium))
      Text(message)
        .font(SerenityType.body)
        .foregroundStyle(SerenityPalette.textSecondary)
        .multilineTextAlignment(.center)
        .fixedSize(horizontal: false, vertical: true)

      if Action.self != EmptyView.self {
        action
          .padding(.top, 4)
      }
    }
    .frame(maxWidth: .infinity)
    .padding(.vertical, 28)
    .padding(.horizontal, 18)
    .background(SerenityPalette.innerCardBackground, in: RoundedRectangle(cornerRadius: 10, style: .continuous))
  }
}

extension SerenityEmptyState where Action == EmptyView {
  init(icon: String, title: String, message: String) {
    self.init(icon: icon, title: title, message: message) { EmptyView() }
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

/// The leading marker on a row — an icon, or a bare dot when only a tint is set.
struct SerenityDropdownGlyph: Hashable {
  let systemImage: String?
  let tint: Color?
}

struct SerenityDropdownOption<Value: Hashable>: Identifiable {
  let value: Value
  let title: String
  let subtitle: String?
  let systemImage: String?
  let tint: Color?

  var id: Value { value }

  var glyph: SerenityDropdownGlyph? {
    guard systemImage != nil || tint != nil else { return nil }
    return SerenityDropdownGlyph(systemImage: systemImage, tint: tint)
  }

  init(
    value: Value,
    title: String,
    subtitle: String? = nil,
    systemImage: String? = nil,
    tint: Color? = nil
  ) {
    self.value = value
    self.title = title
    self.subtitle = subtitle
    self.systemImage = systemImage
    self.tint = tint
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

private struct SerenityScrollMetrics: Equatable {
  var offset: CGFloat
  var content: CGFloat
  var viewport: CGFloat
}

struct SerenityThemedScrollView<Content: View>: View {
  @Environment(\.serenityCompactLayout) private var compactLayout

  private let content: Content

  @State private var contentHeight: CGFloat = 0
  @State private var viewportHeight: CGFloat = 0
  @State private var scrollOffset: CGFloat = 0
  @State private var hovered = false

  init(@ViewBuilder content: () -> Content) {
    self.content = content()
  }

  /// The custom scrollbar is a hover affordance; a phone uses the system one.
  private var shouldShowScrollbar: Bool {
    !compactLayout && viewportHeight > 0 && contentHeight > viewportHeight + 4
  }

  private var thumbHeight: CGFloat {
    guard shouldShowScrollbar else { return 0 }
    let trackHeight = max(viewportHeight - 24, 1)
    return min(trackHeight, max(44, trackHeight * viewportHeight / contentHeight))
  }

  private var thumbOffset: CGFloat {
    guard shouldShowScrollbar else { return 0 }
    let trackHeight = max(viewportHeight - 24, 1)
    let maxScrollOffset = max(contentHeight - viewportHeight, 1)
    let maxThumbOffset = max(trackHeight - thumbHeight, 0)
    return 12 + min(max(scrollOffset / maxScrollOffset, 0), 1) * maxThumbOffset
  }

  var body: some View {
    if #available(macOS 15.0, iOS 18.0, *) {
      ScrollView(.vertical, showsIndicators: false) {
        content
      }
      .onScrollGeometryChange(for: SerenityScrollMetrics.self) { geometry in
        SerenityScrollMetrics(
          offset: max(0, geometry.contentOffset.y),
          content: geometry.contentSize.height,
          viewport: geometry.containerSize.height
        )
      } action: { _, metrics in
        scrollOffset = metrics.offset
        contentHeight = metrics.content
        viewportHeight = metrics.viewport
      }
      .overlay(alignment: .topTrailing) {
        if shouldShowScrollbar {
          scrollbar
            .opacity(hovered ? 1 : 0.72)
            .animation(.easeOut(duration: 0.16), value: hovered)
        }
      }
      .onHover { isHovering in
        hovered = isHovering
      }
    } else {
      ScrollView(.vertical) {
        content
      }
      .scrollIndicators(.automatic)
    }
  }

  private var scrollbar: some View {
    ZStack(alignment: .top) {
      Capsule()
        .fill(SerenityPalette.thinBorder.opacity(0.55))
        .frame(width: 5)

      Capsule()
        .fill(SerenityPalette.textSecondary.opacity(hovered ? 0.62 : 0.42))
        .frame(width: 5, height: thumbHeight)
        .offset(y: thumbOffset)
    }
    .frame(width: 12)
    .padding(.trailing, 6)
    .allowsHitTesting(false)
  }
}

struct SerenityTagInputField: View {
  @Binding var tags: [String]
  @Binding var inputText: String

  let emptyPlaceholder: String
  let filledPlaceholder: String

  init(
    tags: Binding<[String]>,
    inputText: Binding<String>,
    emptyPlaceholder: String = "Add a tag, press comma or return",
    filledPlaceholder: String = "Add another tag..."
  ) {
    _tags = tags
    _inputText = inputText
    self.emptyPlaceholder = emptyPlaceholder
    self.filledPlaceholder = filledPlaceholder
  }

  var body: some View {
    VStack(alignment: .leading, spacing: 8) {
      if !tags.isEmpty {
        SerenityFlowLayout(spacing: 6) {
          ForEach(tags, id: \.self) { tag in
            tagChip(tag)
          }
        }
      }

      TextField(tags.isEmpty ? emptyPlaceholder : filledPlaceholder, text: $inputText)
        .textFieldStyle(.plain)
        .serenityInputField()
        .onChange(of: inputText) { _, newValue in
          handleInputChange(newValue)
        }
        .onSubmit {
          commitPendingTag()
        }
    }
  }

  func committedTagsIncludingPendingInput() -> [String] {
    let pendingTag = inputText.trimmingCharacters(in: .whitespacesAndNewlines)
    guard !pendingTag.isEmpty, !tags.contains(pendingTag) else { return tags }
    return tags + [pendingTag]
  }

  private func tagChip(_ tag: String) -> some View {
    HStack(spacing: 6) {
      Text(tag)
        .font(SerenityType.caption)
        .foregroundStyle(SerenityPalette.textPrimary)
      Button {
        removeTag(tag)
      } label: {
        Image(systemName: "xmark")
          .font(SerenityType.scaledSystem(size: 9, weight: .semibold))
          .foregroundStyle(SerenityPalette.textSecondary)
      }
      .buttonStyle(.plain)
    }
    .padding(.horizontal, 8)
    .padding(.vertical, 4)
    .background(SerenityPalette.headerIconBackground, in: RoundedRectangle(cornerRadius: 6))
    .overlay(
      RoundedRectangle(cornerRadius: 6, style: .continuous)
        .stroke(SerenityPalette.thinBorder, lineWidth: 1)
    )
  }

  private func handleInputChange(_ value: String) {
    guard value.contains(",") else { return }
    let parts = value.split(separator: ",", omittingEmptySubsequences: false)
    let tagsToCommit = parts.dropLast()
      .map { String($0).trimmingCharacters(in: .whitespacesAndNewlines) }
      .filter { !$0.isEmpty }
    for tag in tagsToCommit where !tags.contains(tag) {
      tags.append(tag)
    }
    inputText = String(parts.last ?? "")
  }

  private func commitPendingTag() {
    let trimmed = inputText.trimmingCharacters(in: .whitespacesAndNewlines)
    inputText = ""
    guard !trimmed.isEmpty, !tags.contains(trimmed) else { return }
    tags.append(trimmed)
  }

  private func removeTag(_ tag: String) {
    tags.removeAll { $0 == tag }
  }
}

/// `field` is a standalone form control; `inline` is a quiet toolbar control that
/// borrows the surface it sits on and only reveals chrome on hover.
enum SerenityDropdownStyle {
  case field
  case inline
}

struct SerenityDropdownField<Value: Hashable, Footer: View>: View {
  let placeholder: String
  let options: [SerenityDropdownOption<Value>]
  let maxMenuHeight: CGFloat
  let footerDismissesOnTap: Bool
  let style: SerenityDropdownStyle
  let searchable: Bool
  let footer: Footer

  @Binding var selection: Value
  @State private var showingPopover = false
  @State private var hovered = false
  @State private var hoveredOption: Value?
  @State private var searchText = ""
  @FocusState private var searchFocused: Bool
  @State private var menuContentHeight: CGFloat = 0
  @State private var menuViewportHeight: CGFloat = 0
  @State private var menuScrollOffset: CGFloat = 0

  private var selectedOption: SerenityDropdownOption<Value>? {
    options.first { $0.value == selection }
  }

  /// Long enough that scrolling, not reading, is how the list gets used.
  private var isLongList: Bool { options.count > 8 }

  /// A search field only earns its space once scrolling becomes the alternative.
  private var showsSearchField: Bool { searchable && isLongList }

  /// The glyph most rows share tells you nothing about any one of them, so a
  /// long list drops it and keeps only the markers that set a row apart.
  private var repeatedRowGlyph: SerenityDropdownGlyph? {
    guard isLongList else { return nil }
    let tally = options.reduce(into: [SerenityDropdownGlyph: Int]()) { counts, option in
      guard let glyph = option.glyph else { return }
      counts[glyph, default: 0] += 1
    }
    guard let winner = tally.max(by: { $0.value < $1.value }), winner.value * 2 > options.count else {
      return nil
    }
    return winner.key
  }

  private var visibleOptions: [SerenityDropdownOption<Value>] {
    let query = searchText.trimmingCharacters(in: .whitespacesAndNewlines)
    guard showsSearchField, !query.isEmpty else { return options }
    return options.filter { option in
      option.title.localizedCaseInsensitiveContains(query)
        || (option.subtitle?.localizedCaseInsensitiveContains(query) ?? false)
    }
  }

  private var isInline: Bool { style == .inline }

  private var isActive: Bool { hovered || showingPopover }

  private var triggerShape: RoundedRectangle {
    RoundedRectangle(cornerRadius: isInline ? 8 : 12, style: .continuous)
  }

  private var triggerLabelColor: Color {
    guard selectedOption != nil else { return SerenityPalette.textSecondary }
    guard isInline else { return SerenityPalette.textPrimary }
    return isActive ? SerenityPalette.textPrimary : SerenityPalette.textSecondary
  }

  @ViewBuilder
  private var triggerBackground: some View {
    if isInline {
      triggerShape.fill(isActive ? SerenityPalette.inputBackgroundHover : Color.clear)
    } else {
      triggerShape.fill(isActive ? SerenityPalette.inputBackgroundHover : SerenityPalette.inputBackground)
    }
  }

  @ViewBuilder
  private var triggerBorder: some View {
    if isInline {
      triggerShape.stroke(isActive ? SerenityPalette.thinBorder : Color.clear, lineWidth: 1)
    } else {
      ZStack {
        triggerShape.stroke(isActive ? SerenityPalette.border : SerenityPalette.thinBorder, lineWidth: 1)
        triggerShape.stroke(SerenityPalette.highlightStroke, lineWidth: 1)
      }
    }
  }

  private var shouldShowMenuScrollbar: Bool {
    menuViewportHeight > 0 && menuContentHeight > menuViewportHeight + 4
  }

  private var menuScrollbarThumbHeight: CGFloat {
    guard shouldShowMenuScrollbar else { return 0 }
    let trackHeight = max(menuViewportHeight - 12, 1)
    return min(trackHeight, max(34, trackHeight * menuViewportHeight / menuContentHeight))
  }

  private var menuScrollbarThumbOffset: CGFloat {
    guard shouldShowMenuScrollbar else { return 0 }
    let trackHeight = max(menuViewportHeight - 12, 1)
    let maxScrollOffset = max(menuContentHeight - menuViewportHeight, 1)
    let maxThumbOffset = max(trackHeight - menuScrollbarThumbHeight, 0)
    return 6 + min(max(menuScrollOffset / maxScrollOffset, 0), 1) * maxThumbOffset
  }

  var body: some View {
    Button {
      showingPopover.toggle()
    } label: {
      HStack(spacing: isInline ? 6 : 9) {
        if let selectedOption, let systemImage = selectedOption.systemImage {
          Image(systemName: systemImage)
            .font(SerenityType.scaledSystem(size: isInline ? 11 : 12, weight: .semibold))
            .foregroundStyle(selectedOption.tint ?? SerenityPalette.accent)
        } else if let selectedOption, let tint = selectedOption.tint {
          Circle()
            .fill(tint)
            .frame(width: isInline ? 8 : 9, height: isInline ? 8 : 9)
        }

        Text(selectedOption?.title ?? placeholder)
          .font(isInline ? SerenityType.bodyMedium : SerenityType.body)
          .foregroundStyle(triggerLabelColor)
          .lineLimit(1)

        if !isInline {
          Spacer(minLength: 0)
        }

        Image(systemName: "chevron.down")
          .font(SerenityType.scaledSystem(size: isInline ? 9 : 10, weight: .semibold))
          .foregroundStyle(SerenityPalette.textSecondary)
          .rotationEffect(.degrees(showingPopover ? 180 : 0))
      }
      .padding(.horizontal, isInline ? 8 : 12)
      .padding(.vertical, isInline ? 4 : 9)
      .frame(
        minWidth: isInline ? nil : 160,
        minHeight: isInline ? 26 : 40,
        alignment: .leading
      )
      .background(triggerBackground)
      .overlay(triggerBorder)
      .shadow(
        color: isInline ? .clear : SerenityPalette.controlGlow.opacity(isActive ? 0.12 : 0.06),
        radius: isActive ? 8 : 5,
        x: 0,
        y: 1
      )
    }
    .buttonStyle(.plain)
    .disabled(options.isEmpty)
    .accessibilityLabel(placeholder)
    .accessibilityValue(selectedOption?.title ?? "No selection")
    .onHover { isHovering in
      hovered = isHovering
    }
    .animation(.easeOut(duration: 0.16), value: hovered)
    .animation(.easeOut(duration: 0.16), value: showingPopover)
    .popover(isPresented: $showingPopover, arrowEdge: .bottom) {
      dropdownMenu
        .padding(8)
        .frame(minWidth: 220)
    }
    .onChange(of: showingPopover) { _, isPresented in
      searchText = ""
      searchFocused = isPresented && showsSearchField
    }
  }

  private var dropdownMenu: some View {
    VStack(alignment: .leading, spacing: 6) {
      if showsSearchField {
        dropdownSearchField
      }

      dropdownScrollArea

      footer
        .simultaneousGesture(
          TapGesture().onEnded {
            if footerDismissesOnTap {
              showingPopover = false
            }
          }
        )
    }
    .padding(4)
    .background(SerenityPalette.panelBackground, in: RoundedRectangle(cornerRadius: 14, style: .continuous))
    .overlay(
      RoundedRectangle(cornerRadius: 14, style: .continuous)
        .stroke(SerenityPalette.border, lineWidth: 1)
    )
  }

  private var dropdownSearchField: some View {
    HStack(spacing: 7) {
      Image(systemName: "magnifyingglass")
        .font(SerenityType.scaledSystem(size: 11, weight: .semibold))
        .foregroundStyle(SerenityPalette.textSecondary)

      TextField("Filter", text: $searchText)
        .textFieldStyle(.plain)
        .font(SerenityType.scaledSystem(size: 13, weight: .medium))
        .foregroundStyle(SerenityPalette.textPrimary)
        .focused($searchFocused)

      if searchText.isEmpty {
        Text("\(options.count)")
          .font(SerenityType.caption)
          .foregroundStyle(SerenityPalette.textSecondary)
      } else {
        Button {
          searchText = ""
          searchFocused = true
        } label: {
          Image(systemName: "xmark.circle.fill")
            .font(SerenityType.scaledSystem(size: 11, weight: .semibold))
            .foregroundStyle(SerenityPalette.textSecondary)
        }
        .buttonStyle(.plain)
        .accessibilityLabel("Clear filter")
      }
    }
    .padding(.horizontal, 10)
    .padding(.vertical, 7)
    .background(
      RoundedRectangle(cornerRadius: 9, style: .continuous)
        .fill(SerenityPalette.inputBackground)
    )
    .overlay(
      RoundedRectangle(cornerRadius: 9, style: .continuous)
        .stroke(SerenityPalette.thinBorder, lineWidth: 1)
    )
  }

  @ViewBuilder
  private var dropdownScrollArea: some View {
    if #available(macOS 15.0, iOS 18.0, *) {
      ScrollView(.vertical, showsIndicators: false) {
        dropdownOptionsList
      }
      .frame(maxHeight: maxMenuHeight)
      .fixedSize(horizontal: false, vertical: true)
      .onScrollGeometryChange(for: SerenityScrollMetrics.self) { geometry in
        SerenityScrollMetrics(
          offset: max(0, geometry.contentOffset.y),
          content: geometry.contentSize.height,
          viewport: geometry.containerSize.height
        )
      } action: { _, metrics in
        menuScrollOffset = metrics.offset
        menuContentHeight = metrics.content
        menuViewportHeight = metrics.viewport
      }
      .overlay(alignment: .topTrailing) {
        if shouldShowMenuScrollbar {
          Capsule()
            .fill(SerenityPalette.textSecondary.opacity(0.48))
            .frame(width: 4, height: menuScrollbarThumbHeight)
            .offset(y: menuScrollbarThumbOffset)
            .padding(.trailing, 2)
            .allowsHitTesting(false)
        }
      }
    } else {
      ScrollView(.vertical) {
        dropdownOptionsList
      }
      .frame(maxHeight: maxMenuHeight)
      .fixedSize(horizontal: false, vertical: true)
      .scrollIndicators(.automatic)
    }
  }

  private var dropdownOptionsList: some View {
    let shown = visibleOptions
    return VStack(alignment: .leading, spacing: 2) {
      if shown.isEmpty {
        Text(options.isEmpty ? "No options" : "No matches")
          .font(SerenityType.caption)
          .foregroundStyle(SerenityPalette.textSecondary)
          .frame(maxWidth: .infinity, alignment: .leading)
          .padding(.horizontal, 10)
          .padding(.vertical, 8)
      } else {
        let repeated = repeatedRowGlyph
        ForEach(shown) { option in
          dropdownRow(option, suppressing: repeated)
        }
      }
    }
  }

  private func dropdownRow(
    _ option: SerenityDropdownOption<Value>,
    suppressing repeated: SerenityDropdownGlyph?
  ) -> some View {
    let isSelected = option.value == selection
    let isHovered = hoveredOption == option.value

    return Button {
      selection = option.value
      showingPopover = false
    } label: {
      HStack(spacing: 8) {
        if repeated == nil || option.glyph != repeated {
          if let systemImage = option.systemImage {
            Image(systemName: systemImage)
              .font(SerenityType.scaledSystem(size: 12, weight: .semibold))
              .foregroundStyle(option.tint ?? SerenityPalette.accent)
          } else if let tint = option.tint {
            Circle()
              .fill(tint)
              .frame(width: 9, height: 9)
          }
        }

        VStack(alignment: .leading, spacing: 1) {
          Text(option.title)
            .font(SerenityType.scaledSystem(size: 13, weight: .medium))
            .foregroundStyle(SerenityPalette.textPrimary)
            .lineLimit(1)

          if let subtitle = option.subtitle, !subtitle.isEmpty {
            Text(subtitle)
              .font(SerenityType.caption)
              .foregroundStyle(SerenityPalette.textSecondary)
              .lineLimit(1)
          }
        }

        Spacer(minLength: 8)

        if isSelected {
          Image(systemName: "checkmark")
            .font(SerenityType.scaledSystem(size: 11, weight: .bold))
            .foregroundStyle(SerenityPalette.accent)
        }
      }
      .padding(.horizontal, 10)
      .padding(.vertical, 5)
      .frame(maxWidth: .infinity, alignment: .leading)
      .background(
        RoundedRectangle(cornerRadius: 8, style: .continuous)
          .fill(isSelected ? SerenityPalette.activeItemBackground.opacity(0.72) : SerenityPalette.panelBackgroundRaised.opacity(isHovered ? 0.48 : 0))
      )
    }
    .buttonStyle(.plain)
    .onHover { isHovering in
      hoveredOption = isHovering ? option.value : nil
    }
  }
}

extension SerenityDropdownField where Footer == EmptyView {
  init(
    placeholder: String,
    selection: Binding<Value>,
    options: [SerenityDropdownOption<Value>],
    maxMenuHeight: CGFloat = 320,
    style: SerenityDropdownStyle = .field,
    searchable: Bool = false
  ) {
    self.placeholder = placeholder
    self._selection = selection
    self.options = options
    self.maxMenuHeight = maxMenuHeight
    self.footerDismissesOnTap = false
    self.style = style
    self.searchable = searchable
    self.footer = EmptyView()
  }
}

extension SerenityDropdownField {
  init(
    placeholder: String,
    selection: Binding<Value>,
    options: [SerenityDropdownOption<Value>],
    maxMenuHeight: CGFloat = 320,
    footerDismissesOnTap: Bool = true,
    style: SerenityDropdownStyle = .field,
    searchable: Bool = false,
    @ViewBuilder footer: () -> Footer
  ) {
    self.placeholder = placeholder
    self._selection = selection
    self.options = options
    self.maxMenuHeight = maxMenuHeight
    self.footerDismissesOnTap = footerDismissesOnTap
    self.style = style
    self.searchable = searchable
    self.footer = footer()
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

  /// Controls sized to their label on the Mac read as stray fragments in a
  /// phone-width column, so they fill it instead.
  @ViewBuilder
  func serenityFullWidthOnCompact(_ compact: Bool) -> some View {
    if compact {
      frame(maxWidth: .infinity)
    } else {
      self
    }
  }

  /// A Mac sheet needs an explicit minimum size; on iOS the presentation sizes
  /// itself, and a minimum wider than the screen clips the content.
  @ViewBuilder
  func serenityDesktopSheetSize(minWidth: CGFloat, minHeight: CGFloat) -> some View {
#if os(macOS)
    frame(minWidth: minWidth, minHeight: minHeight)
#else
    self
#endif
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
