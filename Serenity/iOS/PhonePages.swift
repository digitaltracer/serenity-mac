#if os(iOS)
import SwiftUI

/// The pages that slide over everything: search, the menu, and what the menu opens.
@MainActor
final class PhonePages: ObservableObject {
  enum Page: Hashable {
    case menu, search, goals, standup, review, settings

    var title: String {
      switch self {
      case .menu: "Menu"
      case .search: "Search"
      case .goals: "Goals"
      case .standup: "Stand-up"
      case .review: "Review"
      case .settings: "Settings"
      }
    }

    init?(_ section: AppSection?) {
      switch section {
      case .goals: self = .goals
      case .standup: self = .standup
      case .review: self = .review
      case .settings, .integrations: self = .settings
      default: return nil
      }
    }
  }

  @Published private(set) var stack: [Page] = []
  @Published var startsFocus = false
  @Published var showsDayPlan = false
  /// What Plan should open on, asked for from somewhere else.
  @Published var plan: PhonePlanRequest?

  func open(_ page: Page) {
    guard stack.last != page else { return }
    stack.append(page)
  }

  func back() { if !stack.isEmpty { stack.removeLast() } }
  func closeAll() { stack = [] }
}

struct PhonePagesHost: View {
  @EnvironmentObject private var appState: AppState
  @ObservedObject var pages: PhonePages
  @Environment(\.accessibilityReduceMotion) private var reduceMotion
  @State private var pull: CGFloat = 0

  var body: some View {
    GeometryReader { box in
      ZStack {
        ForEach(Array(pages.stack.enumerated()), id: \.offset) { i, page in
          let isTop = i == pages.stack.count - 1
          PhonePageFrame(back: i > 0 ? pages.stack[i - 1].title : "Back") { pages.back() } content: { content(page) }
            .offset(x: isTop ? pull : 0)
            .accessibilityHidden(!isTop)
            .transition(.move(edge: .trailing))
            .overlay(alignment: .leading) { if isTop { edge(box.size.width) } }
        }
      }
    }
    .animation(SerenityLook.Motion.calm(SerenityLook.Motion.ease(0.52), reduceMotion), value: pages.stack)
  }

  /// A finger from the left edge takes the page back, as everywhere on the phone.
  private func edge(_ width: CGFloat) -> some View {
    Color.clear
      .frame(width: 18)
      .contentShape(Rectangle())
      .gesture(DragGesture(minimumDistance: 8, coordinateSpace: .global)
        .onChanged { pull = max(0, $0.translation.width) }
        .onEnded { drag in
          let leaves = drag.predictedEndTranslation.width > width * 0.5
          withAnimation(SerenityLook.Motion.calm(SerenityLook.Motion.ease(0.35), reduceMotion)) {
            if leaves { pages.back() }
            pull = 0
          }
        })
      .accessibilityHidden(true)
  }

  @ViewBuilder
  private func content(_ page: PhonePages.Page) -> some View {
    switch page {
    case .menu: PhoneMenuPage()
    case .search: PhoneSearchPage()
    case .goals: PhoneOldPage { PhoneGoalsView() }
    case .standup: PhoneOldPage { SectionView(section: .standup, showsPageHeader: false) }
    case .review: PhoneOldPage { SectionView(section: .review, showsPageHeader: false) }
    case .settings: PhoneOldPage { SectionView(section: .settings, showsPageHeader: false) }
    }
  }
}

private struct PhoneOldPage<Content: View>: View {
  @ViewBuilder let content: Content
  var body: some View { NavigationStack { content.background { SerenityDetailBackground() }.toolbar(.hidden, for: .navigationBar) } }
}

/// The way back at the top, and the page under it.
struct PhonePageFrame<Content: View>: View {
  let back: String
  let leave: () -> Void
  @ViewBuilder let content: Content

  var body: some View {
    VStack(spacing: 0) {
      HStack {
        Button(action: leave) {
          HStack(spacing: 2) {
            SerenityIconView(.back)
            Text(back).look(PhoneText.row)
          }
          .foregroundStyle(PhoneLook.ink)
          .frame(minHeight: 44)
          .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel("Back")
        Spacer()
      }
      .padding(.horizontal, 14)
      content.frame(maxWidth: .infinity, maxHeight: .infinity)
    }
    .background(PhoneLook.background.ignoresSafeArea())
  }
}

/// The body of a page: its name, one figure when it has one, and what scrolls under them.
struct PhonePageBody<Content: View>: View {
  let title: String
  var figure: (number: String, unit: String)?
  @ViewBuilder let content: Content

  var body: some View {
    ScrollView {
      VStack(alignment: .leading, spacing: 0) {
        HStack(alignment: .lastTextBaseline, spacing: 12) {
          Text(title)
            .look(SerenityLook.TextStyle(size: 32, weight: .semibold, tracking: -0.032, scalesWith: .largeTitle, growth: 1.5))
            .accessibilityAddTraits(.isHeader)
          Spacer(minLength: 0)
          if let figure {
            HStack(alignment: .firstTextBaseline, spacing: 6) {
              Text(verbatim: figure.number).look(SerenityLook.TextStyle(size: 46, weight: .light, tracking: -0.045, scalesWith: .largeTitle, growth: 1.3)).monospacedDigit().contentTransition(.numericText())
              Text(figure.unit).look(PhoneText.note).foregroundStyle(PhoneLook.dim)
            }
            .accessibilityElement(children: .combine)
          }
        }
        .foregroundStyle(PhoneLook.ink)
        .lineLimit(1)
        .minimumScaleFactor(0.7)
        .frame(minHeight: 54, alignment: .bottom)
        .padding(.bottom, 12)
        content
      }
      .padding(.horizontal, 22)
      .padding(.bottom, 40)
      .frame(maxWidth: .infinity, alignment: .leading)
    }
    .scrollIndicators(.hidden)
    .scrollDismissesKeyboard(.interactively)
  }
}

/// A line that opens something: its icon, its name, and how that stands now.
struct PhoneLinkRow: View {
  var icon: SerenityIcon?
  let title: String
  var note: String?
  var isLast = false
  let open: () -> Void

  var body: some View {
    Button(action: open) {
      HStack(spacing: 16) {
        if let icon { SerenityIconView(icon).foregroundStyle(PhoneLook.ink) }
        VStack(alignment: .leading, spacing: 1) {
          Text(title).look(SerenityLook.TextStyle(size: 18, weight: .medium, tracking: -0.012)).foregroundStyle(PhoneLook.ink)
          if let note { Text(note).look(PhoneText.note).foregroundStyle(PhoneLook.dim) }
        }
        .multilineTextAlignment(.leading)
        .padding(.vertical, 10)
        Spacer(minLength: 8)
        SerenityIconView(.forward).foregroundStyle(PhoneLook.dim)
      }
      .frame(minHeight: 72)
      .contentShape(Rectangle())
      .overlay(alignment: .bottom) { if !isLast { PhoneLook.hairline.frame(height: 1) } }
    }
    .buttonStyle(.plain)
    .accessibilityElement(children: .combine)
    .accessibilityAddTraits(.isButton)
  }
}

private struct PhoneMenuPage: View {
  @EnvironmentObject private var appState: AppState
  @EnvironmentObject private var pages: PhonePages
  @State private var standupPending = 0

  var body: some View {
    let goals = appState.goalReports().filter { $0.kind != .area && $0.goal.status == .active && !$0.isPaused }
    PhonePageBody(title: "Menu") {
      PhoneLinkRow(icon: .goals, title: "Goals", note: goals.isEmpty ? "None under way" : "\(goals.filter { !$0.isSlipping }.count) of \(goals.count) on pace") { pages.open(.goals) }
      PhoneLinkRow(icon: .standup, title: "Stand-up", note: standupPending == 0 ? "Nothing new to say yet" : "\(standupPending) thing\(standupPending == 1 ? "" : "s") to say") { pages.open(.standup) }
      PhoneLinkRow(icon: .review, title: "Review", note: appState.isWeeklyReviewDue ? "This week's is waiting" : "Finished for this week") { pages.open(.review) }
      PhoneLinkRow(icon: .settings, title: "Settings", note: "\(appState.themePreference.title), nudges, keys, lock", isLast: true) { pages.open(.settings) }
      PhoneHeading("Now and then").padding(.horizontal, -8).padding(.top, 8)
      quiet("Start a focus", "On anything, for any length") { pages.startsFocus = true }
      quiet("Today, hour by hour", "Sessions and meetings, and what still fits") { pages.showsDayPlan = true }
      quiet("Close the day", appState.isShutdownDone ? "Closed. It can be opened again" : "Settle what is open and pick tomorrow's three") { appState.isShutdownPresented = true }
      quiet("Help", nil, isLast: true) { appState.openHelpCenter() }
    }
    .task { standupPending = await appState.standupPendingCount() }
  }

  private func quiet(_ title: String, _ note: String?, isLast: Bool = false, _ run: @escaping () -> Void) -> some View {
    Button(action: run) {
      VStack(alignment: .leading, spacing: 1) {
        Text(title).look(PhoneText.body).foregroundStyle(PhoneLook.ink)
        if let note { Text(note).look(PhoneText.detail).foregroundStyle(PhoneLook.dim) }
      }
      .multilineTextAlignment(.leading)
      .padding(.vertical, 8)
      .frame(maxWidth: .infinity, minHeight: 56, alignment: .leading)
      .overlay(alignment: .bottom) { if !isLast { PhoneLook.hairline.frame(height: 1) } }
      .contentShape(Rectangle())
    }
    .buttonStyle(.plain)
  }
}

extension GoalReport {
  /// Behind its pace, or without what it needs to have one.
  var isSlipping: Bool {
    if case .behind = pace { return true }
    return needsSetup
  }
}
#endif
