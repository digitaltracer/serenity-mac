import SwiftUI

typealias DeskLook = SerenityLook.Desk

/// Type on the Mac and iPad.
enum DeskText {
  static func style(_ size: CGFloat, _ weight: Font.Weight = .regular, tracking: CGFloat = 0, figure: Bool = false) -> SerenityLook.TextStyle {
    SerenityLook.TextStyle(face: figure ? .deskFigure : .desk, size: size, weight: weight, tracking: tracking, growth: 1.35)
  }

  static let title = style(26, .semibold, tracking: -0.018)
  static let figure = style(64, .light, tracking: -0.045, figure: true)
  static let tileFigure = style(24, tracking: -0.02, figure: true)
  static let body = style(14)
  static let nav = style(13.5)
  static let row = style(14.5, tracking: -0.004)
  static let opened = style(16.5, .medium, tracking: -0.01)
  static let detail = style(13)
  static let small = style(12.5)
  static let field = style(15)
}

extension View {
  /// Follows the pointer; a finger never hovers.
  func deskHover(_ isOver: Binding<Bool>) -> some View { onHover { isOver.wrappedValue = $0 } }
}

// MARK: - Buttons

/// Text or an icon on nothing, with a ground while the pointer is on it.
struct DeskQuietStyle: ButtonStyle {
  enum Look { case plain, filled, strong, faint }

  var look = Look.plain
  var height: CGFloat = 30
  var padding: CGFloat = 12
  var minWidth: CGFloat?
  var text = DeskText.nav

  func makeBody(configuration: Configuration) -> some View { Shape(style: self, configuration: configuration) }

  private struct Shape: View {
    let style: DeskQuietStyle
    let configuration: Configuration
    @State private var isOver = false
    @Environment(\.isEnabled) private var isEnabled

    var body: some View {
      configuration.label
        .look(weighted)
        .lineLimit(1)
        .foregroundStyle(ink)
        .padding(.horizontal, style.padding)
        .frame(minWidth: style.minWidth, minHeight: style.height)
        .background(ground, in: RoundedRectangle(cornerRadius: 7, style: .continuous))
        .contentShape(Rectangle())
        .opacity(isEnabled ? (configuration.isPressed ? 0.7 : 1) : 0.35)
        .deskHover($isOver)
        .animation(.easeOut(duration: 0.12), value: isOver)
    }

    private var weighted: SerenityLook.TextStyle {
      var text = style.text
      if style.look == .strong || style.look == .filled { text.weight = .medium }
      return text
    }

    private var ink: Color {
      switch style.look {
      case .plain: isOver ? DeskLook.ink : DeskLook.mid
      case .faint: isOver ? DeskLook.ink : DeskLook.dim
      case .filled: DeskLook.ink
      case .strong: DeskLook.panel
      }
    }

    private var ground: Color {
      switch style.look {
      case .plain: isOver ? DeskLook.selected : .clear
      case .faint: .clear
      case .filled: DeskLook.pressed
      case .strong: DeskLook.ink
      }
    }
  }
}

struct DeskIconButton: View {
  let icon: SerenityIcon
  let label: String
  var size: CGFloat = 32
  var iconSize: CGFloat = 18
  var hint: String?
  let action: () -> Void

  var body: some View {
    Button(action: action) { SerenityIconView(icon, size: iconSize, line: icon == .more ? 2.6 : 1.6) }
      .buttonStyle(DeskQuietStyle(height: size, padding: (size - iconSize) / 2))
      .accessibilityLabel(label)
      .help(hint ?? label)
  }
}

// MARK: - Marks

/// The square a task is ticked in.
struct DeskTick: View {
  let isOn: Bool
  var isNext = false
  var size: CGFloat = 18
  @State private var isOver = false

  var body: some View {
    let shape = RoundedRectangle(cornerRadius: size * 0.3, style: .continuous)
    ZStack {
      shape.fill(isOn ? DeskLook.ink : .clear)
      if !isOn { shape.strokeBorder(isOver ? DeskLook.ink : isNext ? DeskLook.accent : DeskLook.ink.opacity(0.34), lineWidth: 1.5) }
      DeskTickMark().trim(from: 0, to: isOn ? 1 : 0)
        .stroke(DeskLook.panel, style: StrokeStyle(lineWidth: size * 0.092, lineCap: .round, lineJoin: .round))
        .frame(width: size * 0.78, height: size * 0.78)
        .animation(.easeOut(duration: 0.28).delay(isOn ? 0.06 : 0), value: isOn)
    }
    .frame(width: size, height: size)
    .animation(.easeOut(duration: 0.18), value: isOn)
    .contentShape(Rectangle().inset(by: -10))
    .deskHover($isOver)
  }
}

private struct DeskTickMark: Shape {
  func path(in rect: CGRect) -> Path {
    func at(_ x: CGFloat, _ y: CGFloat) -> CGPoint { CGPoint(x: rect.minX + x / 24 * rect.width, y: rect.minY + y / 24 * rect.height) }
    var path = Path()
    path.move(to: at(6, 12.5))
    path.addLine(to: at(10, 16.5))
    path.addLine(to: at(18, 7.5))
    return path
  }
}

/// The mark of something that comes back.
struct DeskRepeatMark: View {
  let isOn: Bool
  @State private var isOver = false

  var body: some View {
    SerenityIconView(.repeats, size: 18, line: 1.6)
      .foregroundStyle(isOn || isOver ? DeskLook.ink : DeskLook.mid)
      .rotationEffect(.degrees(isOn ? 180 : isOver ? 50 : 0))
      .animation(SerenityLook.Motion.ease(0.5), value: isOn)
      .animation(SerenityLook.Motion.ease(0.5), value: isOver)
      .contentShape(Rectangle().inset(by: -10))
      .deskHover($isOver)
  }
}

// MARK: - Tiles

struct DeskTile: Identifiable, Equatable {
  let id: String
  let name: String
  let number: String
  let unit: String
}

/// Four places in one row: each shows its number, and the chosen one says what is below.
struct DeskTiles: View {
  let tiles: [DeskTile]
  let selected: String
  let choose: (String) -> Void

  var body: some View {
    HStack(spacing: 8) {
      ForEach(tiles) { tile in Tile(tile: tile, isOn: tile.id == selected) { choose(tile.id) } }
    }
  }

  private struct Tile: View {
    let tile: DeskTile
    let isOn: Bool
    let choose: () -> Void
    @State private var isOver = false

    var body: some View {
      Button(action: choose) {
        VStack(alignment: .leading, spacing: 0) {
          Text(tile.name).minimumScaleFactor(0.85).look(DeskText.detail).foregroundStyle(isOn ? DeskLook.ink : DeskLook.mid)
          Spacer(minLength: 0)
          HStack(alignment: .firstTextBaseline, spacing: 6) {
            Text(verbatim: tile.number).look(DeskText.tileFigure).monospacedDigit().contentTransition(.numericText())
              .foregroundStyle(isOn ? DeskLook.ink : DeskLook.mid)
            Text(verbatim: tile.unit).look(DeskText.detail).foregroundStyle(DeskLook.dim).minimumScaleFactor(0.8)
          }
        }
        .lineLimit(1)
        .padding(.horizontal, 14)
        .padding(.top, 12)
        .padding(.bottom, 11)
        .frame(maxWidth: .infinity, minHeight: 72, maxHeight: 72, alignment: .leading)
        .background(isOn || isOver ? DeskLook.pressed : DeskLook.raised, in: RoundedRectangle(cornerRadius: 10, style: .continuous))
        .contentShape(Rectangle())
      }
      .buttonStyle(.plain)
      .deskHover($isOver)
      .animation(.easeOut(duration: 0.2), value: isOn || isOver)
      .accessibilityElement(children: .ignore)
      .accessibilityLabel("\(tile.name), \(tile.number) \(tile.unit)")
      .accessibilityAddTraits(isOn ? [.isButton, .isSelected] : .isButton)
    }
  }
}

// MARK: - The small menu

/// The one menu that can be open, drawn over the page so that no list cuts it off.
struct DeskMenu {
  let id: String
  var width: CGFloat = 212
  let content: AnyView
}

struct DeskMenuKey: PreferenceKey {
  static let defaultValue: Anchor<CGRect>? = nil
  static func reduce(value: inout Anchor<CGRect>?, nextValue: () -> Anchor<CGRect>?) { value = value ?? nextValue() }
}

/// One line in a menu.
struct DeskMenuRow: View {
  let title: String
  var note = ""
  var isChosen = false
  let choose: () -> Void
  @State private var isOver = false

  var body: some View {
    Button(action: choose) {
      HStack(spacing: 12) {
        Text(verbatim: title).look(DeskText.nav).foregroundStyle(DeskLook.ink)
        Spacer(minLength: 0)
        if !note.isEmpty { Text(verbatim: note).look(DeskText.nav).monospacedDigit().foregroundStyle(DeskLook.dim).fixedSize() }
        if isChosen { SerenityIconView(.tick, size: 16).foregroundStyle(DeskLook.ink) }
      }
      .lineLimit(1)
      .padding(.horizontal, 9)
      .frame(height: 30)
      .background(isOver ? DeskLook.selected : .clear, in: RoundedRectangle(cornerRadius: 6, style: .continuous))
      .contentShape(Rectangle())
    }
    .buttonStyle(.plain)
    .deskHover($isOver)
    .accessibilityAddTraits(isChosen ? .isSelected : [])
  }
}

/// Puts the menu under the button that opened it, or over it when there is no room below.
struct DeskMenuPlace: Layout {
  let button: CGRect

  func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize { proposal.replacingUnspecifiedDimensions() }

  func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
    guard let menu = subviews.first else { return }
    let size = menu.sizeThatFits(ProposedViewSize(width: nil, height: bounds.height - 16))
    let below = bounds.minY + button.maxY + 5, above = bounds.minY + button.minY - 5 - size.height
    let fitsBelow = below + size.height <= bounds.maxY - 8, fitsAbove = above >= bounds.minY + 8
    let y = fitsBelow || !fitsAbove ? min(below, bounds.maxY - 8 - size.height) : above
    // With room neither below nor above it stands beside its button, which stays in sight.
    let x = min(fitsBelow || fitsAbove ? bounds.minX + button.minX : bounds.minX + button.maxX + 6, bounds.maxX - 8 - size.width)
    menu.place(at: CGPoint(x: max(x, bounds.minX + 8), y: max(y, bounds.minY + 8)), proposal: ProposedViewSize(size))
  }
}

/// Draws the open menu over whatever this is put on. A click beside it closes it.
struct DeskMenuLayer: ViewModifier {
  @ObservedObject var desk: DeskModel

  func body(content: Content) -> some View {
    content.overlayPreferenceValue(DeskMenuKey.self) { anchor in
      if let anchor, let menu = desk.menu {
        GeometryReader { space in
          Color.clear.contentShape(Rectangle()).onTapGesture { desk.menu = nil }.accessibilityHidden(true)
          DeskMenuPlace(button: space[anchor]) {
            menu.content
              .padding(5)
              .frame(width: menu.width)
              .modifier(DeskFloat())
              .environmentObject(desk)
              .transition(.opacity.combined(with: .offset(y: -5)))
          }
        }
      }
    }
  }
}

/// A floating ground for menus and find.
struct DeskFloat: ViewModifier {
  var radius: CGFloat = 10
  @Environment(\.colorScheme) private var scheme

  func body(content: Content) -> some View {
    let shape = RoundedRectangle(cornerRadius: radius, style: .continuous), isDark = scheme == .dark
    content
      .background(isDark ? DeskLook.floating : DeskLook.panel, in: shape)
      .clipShape(shape)
      .overlay(shape.stroke(isDark ? Color.white.opacity(0.12) : DeskLook.hairline, lineWidth: 1))
      .shadow(color: .black.opacity(isDark ? 0.7 : 0.22), radius: 26, y: 18)
  }
}

extension SerenityLook.Desk {
  static let floating = SerenityLook.Tone(SerenityLook.RGBA(0xFFFFFF), black: SerenityLook.RGBA(0x1F1F23), midnight: SerenityLook.RGBA(0x222936)).color
}

/// A choice shown as a small button that opens its menu.
struct DeskChip<Menu: View>: View {
  let id: String
  let text: String
  /// Nothing was chosen, so it says so quietly.
  var isQuiet = false
  var width: CGFloat = 212
  /// On the open row the chips stand on the panel's own tone.
  var isFilled = false
  @ViewBuilder let menu: () -> Menu

  @EnvironmentObject private var desk: DeskModel
  @State private var isOver = false

  var body: some View {
    let isOpen = desk.menu?.id == id
    Button {
      desk.menu = isOpen ? nil : DeskMenu(id: id, width: width, content: AnyView(menu()))
    } label: {
      Text(verbatim: text).look(DeskText.detail).lineLimit(1)
        .foregroundStyle(isQuiet && !isOver && !isOpen ? DeskLook.dim : DeskLook.ink)
        .padding(.horizontal, 10)
        .frame(height: 28)
        .background(isOver || isOpen ? DeskLook.pressed : isFilled ? DeskLook.panel : .clear, in: RoundedRectangle(cornerRadius: 7, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: 7, style: .continuous).strokeBorder(DeskLook.hairline, lineWidth: 1))
        .contentShape(Rectangle())
    }
    .buttonStyle(.plain)
    .deskHover($isOver)
    .anchorPreference(key: DeskMenuKey.self, value: .bounds) { isOpen ? $0 : nil }
    .accessibilityValue(isOpen ? "Open" : "")
  }
}

// MARK: - Bars and squares

/// What is done, with a mark where an even pace would be.
struct DeskBar: View {
  let fraction: Double
  var expected: Double?

  var body: some View {
    GeometryReader { space in
      Capsule().fill(DeskLook.pressed)
      Capsule().fill(DeskLook.ink).frame(width: max(0, min(fraction, 1)) * space.size.width)
      if let expected {
        Capsule().fill(DeskLook.accent).frame(width: 2, height: 10)
          .offset(x: min(max(expected, 0), 1) * space.size.width - 1, y: -3)
      }
    }
    .frame(height: 4)
    .accessibilityHidden(true)
  }
}

/// The last seven days, a square for each, today at the right.
struct DeskWeek: View {
  let days: [RoutineSummary.Bar]
  let today: Date

  var body: some View {
    HStack(spacing: 9) {
      ForEach(Array(days.enumerated()), id: \.offset) { i, day in
        VStack(spacing: 4) {
          RoundedRectangle(cornerRadius: 5, style: .continuous).fill(ground(day)).frame(width: 16, height: 16)
          Text(verbatim: letter(i)).look(DeskText.style(11.5)).foregroundStyle(day.isToday ? DeskLook.mid : DeskLook.dim)
        }
        .frame(width: 16)
      }
    }
    .accessibilityElement(children: .ignore)
    .accessibilityLabel("Kept on \(days.filter { $0.mark == .done }.count) of the last \(days.count) days")
  }

  private func ground(_ day: RoutineSummary.Bar) -> Color {
    guard day.mark == .done else { return day.mark == .skipped ? DeskLook.ink.opacity(0.24) : DeskLook.pressed }
    return day.isToday ? DeskLook.accent : DeskLook.ink.opacity(day.isBeforeThisWeek ? RoutineSummary.Bar.faint : 1)
  }

  private func letter(_ i: Int) -> String {
    let calendar = Calendar.current, day = calendar.date(byAdding: .day, value: i - days.count + 1, to: today) ?? today
    return calendar.veryShortStandaloneWeekdaySymbols[calendar.component(.weekday, from: day) - 1]
  }
}

/// The heading every page shares: a name, one line, one figure on the right.
struct DeskHead<Title: View, Line: View, Middle: View>: View {
  let figureLine: String
  let figure: String
  var unit = ""
  @ViewBuilder let title: () -> Title
  @ViewBuilder let line: () -> Line
  @ViewBuilder let middle: () -> Middle

  var body: some View {
    HStack(alignment: .bottom, spacing: 20) {
      VStack(alignment: .leading, spacing: 2) {
        title().look(DeskText.title).foregroundStyle(DeskLook.ink).frame(height: 32)
        line().look(DeskText.body).foregroundStyle(DeskLook.mid).frame(height: 20)
      }
      .lineLimit(1)
      .frame(maxWidth: .infinity, alignment: .leading)
      middle()
      HStack(alignment: .firstTextBaseline, spacing: 14) {
        Text(verbatim: figureLine).look(DeskText.body).foregroundStyle(DeskLook.mid)
        HStack(alignment: .firstTextBaseline, spacing: 4) {
          Text(verbatim: figure).look(DeskText.figure).monospacedDigit().foregroundStyle(DeskLook.ink).contentTransition(.numericText())
            // The figure's tall line must not push the page down.
            .frame(height: 52)
          if !unit.isEmpty { Text(verbatim: unit).look(DeskText.style(22, tracking: -0.02, figure: true)).foregroundStyle(DeskLook.mid) }
        }
      }
      .lineLimit(1)
      .fixedSize()
      .offset(y: -2)
      .accessibilityElement(children: .combine)
    }
    .frame(height: 64, alignment: .bottom)
  }
}

struct DeskHeader<Middle: View>: View {
  let title: String
  let line: String
  let figureLine: String
  let figure: String
  var unit = ""
  @ViewBuilder var middle: () -> Middle

  var body: some View {
    DeskHead(figureLine: figureLine, figure: figure, unit: unit) { Text(verbatim: title).accessibilityAddTraits(.isHeader) } line: { Text(verbatim: line) } middle: { middle() }
  }
}
