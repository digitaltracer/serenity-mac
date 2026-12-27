#if os(iOS)
import SwiftUI

// What Today, Plan, Routines and Journal share: one landscape, the figure over it, and the list under it.

/// The landscape behind the tabs. There is one, so the hill of one tab turns into the hill of the next.
@MainActor
final class PhoneLand: ObservableObject {
  let stage = LandscapeStage()
  fileprivate lazy var view = LandscapeMTKView(stage: stage, part: .whole)

  func followStatusBar() { PhoneStatusBar.set(stage.takesDarkText ? .darkContent : .lightContent) }
}

struct PhoneLandView: UIViewRepresentable {
  let land: PhoneLand

  func makeUIView(context: Context) -> Holder { Holder(land) }
  func updateUIView(_ view: Holder, context: Context) {}

  /// Whichever tab is on screen holds the drawing.
  final class Holder: UIView {
    private let land: PhoneLand

    init(_ land: PhoneLand) {
      self.land = land
      super.init(frame: .zero)
      isUserInteractionEnabled = false
      isAccessibilityElement = false
    }

    @available(*, unavailable) required init?(coder: NSCoder) { fatalError("not used") }

    override func didMoveToWindow() {
      super.didMoveToWindow()
      guard window != nil else { return }
      addSubview(land.view)
      setNeedsLayout()
    }

    override func layoutSubviews() {
      super.layoutSubviews()
      if land.view.superview === self { land.view.frame = bounds }
    }
  }
}

private struct PhoneTabIsShownKey: EnvironmentKey { static let defaultValue = true }

extension EnvironmentValues {
  /// False in a tab that waits behind the one on screen, which must leave the shared landscape alone.
  var phoneTabIsShown: Bool {
    get { self[PhoneTabIsShownKey.self] }
    set { self[PhoneTabIsShownKey.self] = newValue }
  }
}

/// Where things stand on a page, for a given phone and type size.
struct PhonePlaces: Equatable {
  let size: CGSize
  let top: CGFloat
  let foot: CGFloat
  let figure: CGFloat
  let line: CGFloat

  var bar: CGFloat { top + 3 }
  var words: CGFloat { top + 53 }
  var textBottom: CGFloat { words + figure + 7 + line }
  var land: LandscapeLayout {
    LandscapeLayout(width: size.width, height: size.height, horizon: LandscapeLayout.horizon(height: size.height, textBottom: textBottom))
  }
}

/// Measures the page once and hands out its places.
struct PhonePlaced<Content: View>: View {
  @ViewBuilder let content: (PhonePlaces) -> Content
  @ScaledMetric(relativeTo: .largeTitle) private var figure: CGFloat = 76
  @ScaledMetric(relativeTo: .body) private var line: CGFloat = 22

  var body: some View {
    GeometryReader { box in
      let inset = box.safeAreaInsets
      content(PhonePlaces(
        size: CGSize(width: box.size.width, height: box.size.height + inset.top + inset.bottom),
        top: inset.top,
        foot: inset.bottom,
        figure: min(figure, 76 * 1.15),
        line: min(line, 33)
      ))
      .ignoresSafeArea()
    }
    .background(PhoneLook.background.ignoresSafeArea())
  }
}

enum PhoneSky {
  static func ink(_ dark: Bool) -> Color { dark ? Color(red: 0.098, green: 0.094, blue: 0.086) : Color(red: 0.969, green: 0.957, blue: 0.933) }
}

/// The date, and the way to search and the menu.
struct PhoneTopBar: View {
  @EnvironmentObject private var appState: AppState
  @EnvironmentObject private var pages: PhonePages
  let now: Date

  var body: some View {
    HStack(spacing: 0) {
      Text(now.formatted(.dateTime.weekday(.wide).day().month(.wide)).replacingOccurrences(of: ",", with: ""))
        .look(PhoneText.date).opacity(0.8).lineLimit(1).minimumScaleFactor(0.7)
        .accessibilityAddTraits(.isHeader)
      Spacer()
      button(.find, "Search") { appState.openGlobalSearch() }
      button(.menu, "Menu: goals, stand-up, review, settings") { pages.open(.menu) }
    }
  }

  private func button(_ icon: SerenityIcon, _ label: String, _ run: @escaping () -> Void) -> some View {
    Button(action: run) { SerenityIconView(icon).frame(width: 44, height: 44).contentShape(Rectangle()) }
      .buttonStyle(.plain)
      .accessibilityLabel(label)
  }
}

/// Words along the foot of the hill.
struct PhoneHillLabels: View {
  struct Label: Equatable {
    let u: Double
    let text: String
  }

  let layout: LandscapeLayout
  let labels: [Label]

  var body: some View {
    ZStack {
      ForEach(Array(labels.enumerated()), id: \.offset) { _, label in
        Text(verbatim: label.text)
          .look(PhoneText.hour)
          .foregroundStyle(.white.opacity(0.6))
          .lineLimit(1)
          .fixedSize()
          .position(x: layout.x(label.u), y: layout.horizon - 17)
      }
    }
    .frame(width: layout.width, height: layout.height)
    .allowsHitTesting(false)
    .accessibilityHidden(true)
  }
}

/// A figure that counts to its number instead of jumping.
struct PhoneCounted<Figure: View>: View {
  let value: Double
  @ViewBuilder let figure: (Double) -> Figure
  @State private var shown = 0.0
  @Environment(\.accessibilityReduceMotion) private var reduceMotion

  var body: some View {
    Moving(value: shown, figure: figure)
      .onAppear { withAnimation(count) { shown = value } }
      .onChange(of: value) { _, value in withAnimation(count) { shown = value } }
  }

  private var count: Animation? { SerenityLook.Motion.calm(.timingCurve(0.165, 0.84, 0.44, 1, duration: 0.9), reduceMotion) }

  private struct Moving: View, Animatable {
    var value: Double
    let figure: (Double) -> Figure
    var animatableData: Double { get { value } set { value = newValue } }
    var body: some View { figure(value) }
  }
}

// MARK: - The list under the landscape

/// The dark sheet the landscape ends in. An open row comes to rest above the tab bar.
struct PhoneListSheet<Content: View>: View {
  @ObservedObject var list: PhoneListModel
  let height: CGFloat
  let foot: CGFloat
  @ViewBuilder let content: (ScrollViewProxy) -> Content

  @EnvironmentObject private var appState: AppState
  @Environment(\.accessibilityReduceMotion) private var reduceMotion

  var body: some View {
    let covered = max(118, foot + 12)
    ScrollViewReader { scroll in
      ScrollView {
        content(scroll)
          .padding(.horizontal, 16)
          .padding(.top, 16)
          .padding(.bottom, 12)
          .id("top")
      }
      // Counted as covered, so a row that opens comes to rest above the tab bar.
      .safeAreaInset(edge: .bottom, spacing: 0) { Color.clear.frame(height: covered) }
      .scrollIndicators(.hidden)
      .scrollDismissesKeyboard(.interactively)
      .refreshable { await appState.refreshCoreWorkflowData() }
      .onChange(of: list.openID) { _, id in
        guard let id else { return }
        Task {
          try? await Task.sleep(for: .milliseconds(reduceMotion ? 0 : 300))
          withAnimation(moving) {
            // One taller than the room there is starts at its name.
            scroll.scrollTo("row-\(id)", anchor: list.openHeight > height - covered ? .top : nil)
          }
        }
      }
      .onChange(of: list.flash) { _, id in
        if let id { withAnimation(moving) { scroll.scrollTo("row-\(id)") } }
      }
      .onChange(of: list.top) { withAnimation(moving) { scroll.scrollTo("top", anchor: .top) } }
    }
    .background(PhoneLook.background)
    .clipShape(UnevenRoundedRectangle(topLeadingRadius: 30, topTrailingRadius: 30, style: .circular))
  }

  private var moving: Animation? { SerenityLook.Motion.calm(SerenityLook.Motion.row, reduceMotion) }
}

/// What a tab shows below its tiles, sliding in from the side its tile is on.
struct PhoneFaces<Face: Hashable, Content: View>: View {
  let face: Face
  let direction: CGFloat
  @ViewBuilder let content: Content

  var body: some View {
    ZStack(alignment: .topLeading) {
      content
        .id(face)
        .transition(.asymmetric(
          insertion: .offset(x: 18 * direction).combined(with: .opacity).animation(SerenityLook.Motion.swapIn.delay(0.13)),
          removal: .offset(x: -14 * direction).combined(with: .opacity).animation(SerenityLook.Motion.swapOut)
        ))
    }
    .frame(maxWidth: .infinity, alignment: .topLeading)
  }
}

/// The words a list says when there is nothing in it.
struct PhoneNothing: View {
  let text: String
  init(_ text: String) { self.text = text }

  var body: some View {
    Text(text)
      .look(PhoneText.body)
      .foregroundStyle(PhoneLook.dim)
      .multilineTextAlignment(.center)
      .frame(maxWidth: .infinity)
      .padding(.vertical, 36)
      .padding(.horizontal, 24)
  }
}

struct PhoneHeading: View {
  let title: String
  var note: String?

  init(_ title: String, note: String? = nil) {
    self.title = title
    self.note = note
  }

  var body: some View {
    HStack(alignment: .firstTextBaseline) {
      Text(title).look(PhoneText.note)
      Spacer(minLength: 8)
      if let note { Text(note).look(PhoneText.detail) }
    }
    .foregroundStyle(PhoneLook.dim)
    .padding(EdgeInsets(top: 20, leading: 8, bottom: 6, trailing: 8))
    .accessibilityElement(children: .combine)
    .accessibilityAddTraits(.isHeader)
  }
}

// MARK: - A page

/// Plan, Routines and Journal: a figure over a hill whose places can be touched, and a list.
struct PhoneLandPage<Figure: View, Content: View>: View {
  let now: Date
  let line: String
  let labels: [PhoneHillLabels.Label]
  let pose: LandscapeStage.Pose
  let hill: (Double) -> Double
  /// Changes when the hill does.
  let hillKey: AnyHashable
  @ObservedObject var list: PhoneListModel
  /// Where a finger is along the hill, and nil when it is gone.
  let touch: (Double?) -> Void
  @ViewBuilder let figure: Figure
  @ViewBuilder let content: (ScrollViewProxy) -> Content

  @EnvironmentObject private var land: PhoneLand
  @Environment(\.phoneTabIsShown) private var isShown
  @Environment(\.accessibilityReduceMotion) private var reduceMotion
  @Environment(\.colorScheme) private var scheme
  @State private var hasArrived = false

  var body: some View {
    PhonePlaced { places in
      let layout = places.land, height = places.size.height - layout.horizon
      ZStack(alignment: .topLeading) {
        PhoneLandView(land: land)
        PhoneHillLabels(layout: layout, labels: labels)
          .opacity(hasArrived ? 1 : 0)
        PhoneHero(stage: land.stage, now: now, line: line, layout: layout, places: places, touch: touch) { figure }
        PhoneListSheet(list: list, height: height, foot: places.foot, content: content)
          .offset(x: hasArrived ? 0 : 18)
          .opacity(hasArrived ? 1 : 0)
          .background(PhoneLook.background, in: UnevenRoundedRectangle(topLeadingRadius: 30, topTrailingRadius: 30, style: .circular))
          .frame(height: height)
          .offset(y: layout.horizon)
      }
      .frame(width: places.size.width, height: places.size.height, alignment: .topLeading)
      .clipped()
      .onChange(of: layout, initial: true) {
        place(layout)
        // The first measure can be empty, and a hill needs a width.
        if isShown, layout.width > 0 { land.stage.setHill(over: 0.9, hill) }
      }
      .onChange(of: scheme) { place(layout) }
      .onChange(of: isShown, initial: true) { _, shown in
        guard shown else { return hasArrived = false }
        place(layout)
        if layout.width > 0 { land.stage.setHill(over: 0.9, hill) }
        land.stage.turn(pose)
        land.followStatusBar()
        withAnimation(SerenityLook.Motion.calm(SerenityLook.Motion.swapIn, reduceMotion)) { hasArrived = true }
      }
    }
    .onChange(of: hillKey) { if isShown { land.stage.setHill(hill) } }
    .onChange(of: pose) { _, pose in if isShown { land.stage.turn(pose, over: 0.45) } }
  }

  private func place(_ layout: LandscapeLayout) {
    guard isShown, layout.width > 0 else { return }
    land.stage.reduceMotion = reduceMotion
    land.stage.place(layout, theme: LandscapeTheme(dark: scheme == .dark))
  }
}

private struct PhoneHero<Figure: View>: View {
  @ObservedObject var stage: LandscapeStage
  let now: Date
  let line: String
  let layout: LandscapeLayout
  let places: PhonePlaces
  let touch: (Double?) -> Void
  @ViewBuilder let figure: Figure

  var body: some View {
    ZStack(alignment: .topLeading) {
      Color.clear
        .frame(width: layout.width, height: layout.horizon)
        .contentShape(Rectangle())
        .gesture(DragGesture(minimumDistance: 5)
          .onChanged { touch(place($0.location.x)) }
          .onEnded { _ in touch(nil) })
        .simultaneousGesture(SpatialTapGesture().onEnded { tap in
          guard tap.location.y > places.textBottom else { return }
          touch(place(tap.location.x))
          touch(nil)
        })
        .accessibilityHidden(true)
      PhoneTopBar(now: now).padding(.leading, 24).padding(.trailing, 16).frame(width: layout.width, height: 44).offset(y: places.bar)
      VStack(alignment: .leading, spacing: 7) {
        figure.frame(height: places.figure)
        Text(line).look(PhoneText.figureLine).opacity(0.84).lineLimit(1).truncationMode(.tail)
      }
      .accessibilityElement(children: .combine)
      .padding(.leading, 24)
      .padding(.trailing, 20)
      .offset(y: places.words)
      .allowsHitTesting(false)
    }
    .foregroundStyle(PhoneSky.ink(stage.takesDarkText))
    .animation(.easeInOut(duration: 0.5), value: stage.takesDarkText)
  }

  private func place(_ x: CGFloat) -> Double { min(max(layout.u(x), 0), 1) }
}
#endif
