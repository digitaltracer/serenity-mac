import SwiftUI
import Charts
import LocalAuthentication
#if os(macOS)
import AppKit
#elseif os(iOS)
import UIKit
#endif

struct SerenityAppScene: View {
  @ObservedObject var appState: AppState
  @State private var splitViewVisibility: NavigationSplitViewVisibility = .all
  /// Keeps the lock screen up for a moment after unlocking, so its tick is seen before it fades.
  @State private var lockScreenLingers = false
#if os(iOS)
  @Environment(\.horizontalSizeClass) private var horizontalSizeClass
#endif

  var body: some View {
    ZStack {
      if !appState.isLockOverlayVisible {
        appContent
          .safeAreaInset(edge: .top, spacing: 0) {
            if appState.backendSelectionState.activeProfileUnavailable {
              BackendUnavailableBanner()
            }
          }
      }
      if appState.isLockOverlayVisible || lockScreenLingers {
        LocalLockOverlayView()
          .allowsHitTesting(appState.isLockOverlayVisible)
          .transition(.opacity)
          .zIndex(1)
      }
    }
    .onChange(of: appState.isLockOverlayVisible, initial: true) { _, locked in
      if locked {
        lockScreenLingers = true
      } else if lockScreenLingers {
        withAnimation(.easeOut(duration: 0.35).delay(0.45)) { lockScreenLingers = false }
      }
    }
    // Midnight and True Black share the dark appearance, so switching between them must rebuild for colors to re-resolve.
    .id(appState.themePreference.darkStyle)
    .environmentObject(appState)
    .environment(\.serenityCompactLayout, isCompactLayout)
    .groupBoxStyle(SerenityPanelGroupBoxStyle())
    .tint(SerenityPalette.accent)
    .foregroundStyle(SerenityPalette.textPrimary)
    .preferredColorScheme(appState.themePreference.colorScheme)
    .onOpenURL { url in
      if url.scheme == "serenity" {
        appState.phoneDeepLink = url
      } else {
        GoogleCalendarConfiguration.handleSignInURL(url)
      }
    }
    .overlay(alignment: .top) {
      if let toast = appState.activeToast, !isCompactLayout {
        ToastBanner(message: toast.message)
          .padding(.top, 12)
      }
    }
#if os(iOS)
    .overlay(alignment: .bottom) {
      if isCompactLayout, let message = appState.undoToast?.message ?? appState.activeToast?.message {
        PhoneMessageBar(message: message, undo: appState.undoToast.map { _ in { Task { await appState.performUndo() } } })
          .id(message)
          .padding(.horizontal, 20)
          .padding(.bottom, 78)
          .frame(maxHeight: .infinity, alignment: .bottom)
          .ignoresSafeArea(.keyboard, edges: .bottom)
          .transition(.opacity.combined(with: .offset(y: 12)))
      }
    }
    .animation(SerenityLook.Motion.ease(0.4), value: isCompactLayout ? appState.undoToast?.message ?? appState.activeToast?.message : nil)
#endif
    .overlay(alignment: .bottom) {
      if let toast = appState.undoToast, !isCompactLayout {
        UndoToastBanner(
          toast: toast,
          onUndo: { Task { await appState.performUndo() } },
          onDismiss: { appState.dismissUndo() }
        )
        .id(toast.id)
        .padding(.bottom, 28)
        .padding(.horizontal, 16)
        .transition(.move(edge: .bottom).combined(with: .opacity))
      }
    }
    .animation(.spring(response: 0.35, dampingFraction: 0.85), value: appState.undoToast?.id)
    .alert(item: $appState.activeAlert) { alert in
      Alert(title: Text(alert.title), message: Text(alert.message), dismissButton: .default(Text("OK")))
    }
    .sheet(isPresented: $appState.isGlobalSearchPresented, onDismiss: {
      appState.closeGlobalSearch()
    }) {
      GlobalSearchSheet()
        .environmentObject(appState)
        .environment(\.serenityCompactLayout, isCompactLayout)
    }
    .sheet(isPresented: $appState.isInboxTriagePresented) {
      inboxSheet
        .environmentObject(appState)
    }
    .sheet(isPresented: $appState.isShutdownPresented) {
      ShutdownSheet()
        .environmentObject(appState)
        .environment(\.serenityCompactLayout, isCompactLayout)
    }
    .sheet(isPresented: $appState.isVoiceCapturePresented) {
      VoiceCaptureView {
        appState.isVoiceCapturePresented = false
      }
      .environmentObject(appState)
      .environment(\.serenityCompactLayout, isCompactLayout)
    }
    .sheet(isPresented: $appState.isHelpCenterPresented, onDismiss: {
      appState.closeHelpCenter()
    }) {
      HelpCenterSheet()
        .environmentObject(appState)
        .environment(\.serenityCompactLayout, isCompactLayout)
    }
    .task {
      await bootstrap()
    }
    .onAppear {
      activateApplicationIfNeeded()
      AppLogger.info("Native shell loaded")
    }
  }

  /// The Mac sheet lays out each task on one wide row; a phone gets them one at a time.
  @ViewBuilder
  private var inboxSheet: some View {
#if os(iOS)
    if isCompactLayout {
      PhoneInboxSheet()
    } else {
      InboxTriageSheet()
    }
#else
    InboxTriageSheet()
#endif
  }

  @MainActor
  private func bootstrap() async {
    await appState.bootstrapOnce()
  }

  private func activateApplicationIfNeeded() {
#if os(macOS)
    // Opened at login: stay in the menu bar with no window.
    if LoginItem.shared.consumeLoginLaunch() {
      NSApp.setActivationPolicy(.accessory)
      DispatchQueue.main.async {
        NSApp.windows.filter { $0.canBecomeMain }.forEach { $0.close() }
      }
      return
    }
    NSApp.setActivationPolicy(.regular)
    NSApp.activate(ignoringOtherApps: true)
#endif
  }

  /// Only an iPhone-sized surface is compact. Regular-width iPad keeps the
  /// split view, so this is a size-class question rather than a platform one.
  private var isCompactLayout: Bool {
#if os(iOS)
    horizontalSizeClass == .compact
#else
    false
#endif
  }

  @ViewBuilder
  private var appContent: some View {
#if os(iOS)
    if isCompactLayout {
      SerenityPhoneTabShell()
    } else {
      splitViewContent
    }
#else
    splitViewContent
#endif
  }

  private var splitViewContent: some View {
    NavigationSplitView(columnVisibility: $splitViewVisibility) {
      SerenitySidebar(
        selectedSection: Binding(
          get: { appState.selectedSection },
          set: { appState.setSection($0) }
        )
      )
      .navigationSplitViewColumnWidth(min: SerenityChromeMetrics.sidebarMinWidth, ideal: SerenityChromeMetrics.sidebarIdealWidth, max: 246)
    } detail: {
      ZStack {
        SerenityDetailBackground()
        detailContent
      }
    }
    .navigationSplitViewStyle(.balanced)
#if os(macOS)
    .toolbar {
      ToolbarItemGroup(placement: .primaryAction) {
        // The window toolbar fills from the leading edge, so this flexible
        // space is what parks the controls opposite the page header.
        Spacer()

        TopBarButton(symbol: "magnifyingglass", accessibilityLabel: "Search") {
          appState.openGlobalSearch()
        }
        TopBarButton(symbol: "questionmark.circle", accessibilityLabel: "Help") {
          appState.openHelpCenter()
        }
        TopBarButton(symbol: appState.themePreference.topBarSymbol, accessibilityLabel: "Theme") {
          cycleThemePreference()
        }
      }
    }
    .toolbarBackground(.hidden, for: .windowToolbar)
#endif
  }

  @ViewBuilder
  private var detailContent: some View {
#if os(macOS)
    detailNavigationStack
#else
    VStack(spacing: 0) {
      SerenityTopBar()
      detailNavigationStack
    }
#endif
  }

  private var detailNavigationStack: some View {
    NavigationStack {
      if let selectedSection = appState.selectedSection {
        SectionView(section: selectedSection)
          .environmentObject(appState)
      } else {
        ContentUnavailableView("Select a section", systemImage: "sidebar.left")
      }
    }
  }

  private func cycleThemePreference() {
    let all = AppThemePreference.allCases
    guard let currentIndex = all.firstIndex(of: appState.themePreference) else {
      appState.setThemePreference(.system)
      return
    }
    let next = all[(currentIndex + 1) % all.count]
    appState.setThemePreference(next)
  }
}

extension AppThemePreference {
  var colorScheme: ColorScheme? {
    switch self {
    case .system:
      return nil
    case .light:
      return .light
    case .dark, .trueBlack:
      return .dark
    }
  }

  var topBarSymbol: String {
    switch self {
    case .system:
      return "desktopcomputer"
    case .light:
      return "sun.max"
    case .dark:
      return "moon"
    case .trueBlack:
      return "moon.fill"
    }
  }

  var moreRowDetail: String {
    title
  }
}

enum SerenityCursor {
  case arrow
  case iBeam
  case pointingHand
}

struct HoverCursorModifier: ViewModifier {
  let cursor: SerenityCursor

  func body(content: Content) -> some View {
#if os(macOS)
    if #available(macOS 13.0, *) {
      content
        .onContinuousHover { phase in
          switch phase {
          case .active:
            cursor.nativeCursor.set()
          case .ended:
            NSCursor.arrow.set()
          }
        }
    } else {
      content
        .onHover { hovering in
          if hovering {
            cursor.nativeCursor.set()
          } else {
            NSCursor.arrow.set()
          }
        }
    }
#else
    content
#endif
  }
}

extension View {
  func hoverCursor(_ cursor: SerenityCursor) -> some View {
    modifier(HoverCursorModifier(cursor: cursor))
  }
}

#if os(macOS)
extension SerenityCursor {
  var nativeCursor: NSCursor {
    switch self {
    case .arrow:
      return .arrow
    case .iBeam:
      return .iBeam
    case .pointingHand:
      return .pointingHand
    }
  }
}
#endif

struct SerenityDetailBackground: View {
  var body: some View {
    ZStack {
      LinearGradient(
        colors: [
          SerenityPalette.windowBackground,
          SerenityPalette.windowBackgroundDepth,
        ],
        startPoint: .top,
        endPoint: .bottom
      )
      .ignoresSafeArea()

      Circle()
        .fill(SerenityPalette.detailAccentGlow)
        .frame(width: 520, height: 520)
        .blur(radius: 80)
        .offset(x: 220, y: -250)

      Circle()
        .fill(SerenityPalette.ambientGlow)
        .frame(width: 560, height: 560)
        .blur(radius: 100)
        .offset(x: 0, y: 260)
    }
    .allowsHitTesting(false)
  }
}

private struct SerenityPanelGroupBoxStyle: GroupBoxStyle {
  func makeBody(configuration: Configuration) -> some View {
    VStack(alignment: .leading, spacing: 0) {
      configuration.label
        .font(SerenityType.bodyLarge.weight(.semibold))
        .padding(.horizontal, 16)
        .padding(.vertical, 14)
        .frame(maxWidth: .infinity, alignment: .leading)

      Divider()
        .overlay(SerenityPalette.thinBorder)

      configuration.content
        .padding(16)
    }
    .background(SerenityPalette.panelBackground, in: RoundedRectangle(cornerRadius: 14, style: .continuous))
    .overlay(
      RoundedRectangle(cornerRadius: 14, style: .continuous)
        .stroke(SerenityPalette.border, lineWidth: 1)
    )
  }
}

private enum SerenityChromeMetrics {
  static let rowHeight: CGFloat = 32
  static let horizontalPadding: CGFloat = 18
  static let controlSpacing: CGFloat = 8
  static let buttonSize: CGFloat = 32
  static let buttonIconSize: CGFloat = 14
  static let sidebarMinWidth: CGFloat = 214
  static let sidebarIdealWidth: CGFloat = 228
  static let sidebarHeaderIconSize: CGFloat = 30
  static let sidebarHeaderTopPadding: CGFloat = 4
  static let sidebarHeaderBottomPadding: CGFloat = 12
}

#if os(iOS)
private struct SerenityTopBar: View {
  @EnvironmentObject private var appState: AppState

  var body: some View {
    HStack(spacing: SerenityChromeMetrics.controlSpacing) {
      Spacer()

      TopBarButton(symbol: "magnifyingglass", accessibilityLabel: "Search") {
        appState.openGlobalSearch()
      }
      TopBarButton(symbol: "questionmark.circle", accessibilityLabel: "Help") {
        appState.openHelpCenter()
      }
      TopBarButton(symbol: appState.themePreference.topBarSymbol, accessibilityLabel: "Theme") {
        cycleThemePreference()
      }
    }
    .padding(.horizontal, SerenityChromeMetrics.horizontalPadding)
    .frame(height: SerenityChromeMetrics.rowHeight)
    .background(
      LinearGradient(
        colors: [SerenityPalette.sidebarHeaderBackground.opacity(0.95), SerenityPalette.sidebarBackground.opacity(0.9)],
        startPoint: .top,
        endPoint: .bottom
      )
    )
    .overlay(alignment: .bottom) {
      Rectangle()
        .fill(SerenityPalette.thinBorder)
        .frame(height: 1)
    }
  }

  private func cycleThemePreference() {
    let all = AppThemePreference.allCases
    guard let currentIndex = all.firstIndex(of: appState.themePreference) else {
      appState.setThemePreference(.system)
      return
    }

    let next = all[(currentIndex + 1) % all.count]
    appState.setThemePreference(next)
  }
}
#endif

private struct TopBarButton: View {
  @Environment(\.serenityCompactLayout) private var compactLayout
  @State private var hovered = false
  let symbol: String
  let accessibilityLabel: String
  let action: () -> Void

  var body: some View {
    Button(action: action) {
      Image(systemName: symbol)
        .font(SerenityType.scaledSystem(size: compactLayout ? 17 : SerenityChromeMetrics.buttonIconSize, weight: .semibold))
        .foregroundStyle(SerenityPalette.textSecondary)
        .frame(width: buttonSize, height: buttonSize)
        .contentShape(Rectangle())
        .background(
          RoundedRectangle(cornerRadius: 8, style: .continuous)
            .fill(hovered ? SerenityPalette.panelBackgroundRaised : .clear)
        )
        .overlay(
          RoundedRectangle(cornerRadius: 8, style: .continuous)
            .stroke(hovered ? SerenityPalette.thinBorder : .clear, lineWidth: 1)
        )
        .accessibilityLabel(accessibilityLabel)
        .onHover { hovering in
          hovered = hovering
        }
      }
      .buttonStyle(.plain)
      .hoverCursor(.pointingHand)
  }

  private var buttonSize: CGFloat {
    compactLayout ? SerenityTouchMetrics.minimumTarget : SerenityChromeMetrics.buttonSize
  }
}

private struct SerenitySidebar: View {
  @Binding var selectedSection: AppSection?
  @State private var hoveredSection: AppSection?

  private let primarySections: [AppSection] = [.home, .actionHub, .standup, .journal, .goals, .routines, .review]
  private let systemSections: [AppSection] = [.integrations, .settings]

  var body: some View {
    VStack(alignment: .leading, spacing: 0) {
      sidebarHeader

      VStack(alignment: .leading, spacing: 0) {
        Text("NAVIGATION")
          .font(SerenityType.scaledSystem(size: 11, weight: .semibold))
          .tracking(1.1)
          .foregroundStyle(SerenityPalette.textSecondary)
          .padding(.horizontal, 18)
          .padding(.top, 16)

        ScrollView {
          VStack(alignment: .leading, spacing: 4) {
            ForEach(primarySections) { section in
              navRow(section)
            }
          }
          .padding(.horizontal, 14)
          .padding(.top, 10)
        }

        Spacer(minLength: 0)

        Divider()
          .overlay(SerenityPalette.thinBorder)
          .padding(.top, 8)

        VStack(alignment: .leading, spacing: 4) {
          ForEach(systemSections) { section in
            navRow(section)
          }
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 12)
      }
    }
    .background(SerenityPalette.sidebarBackground)
  }

  private var sidebarHeader: some View {
    HStack(spacing: 10) {
      Image("SerenityAppMark")
        .resizable()
        .aspectRatio(contentMode: .fit)
        .frame(width: SerenityChromeMetrics.sidebarHeaderIconSize, height: SerenityChromeMetrics.sidebarHeaderIconSize)
        .accessibilityHidden(true)

      VStack(alignment: .leading, spacing: 1) {
        Text("Serenity Notes")
          .font(SerenityType.bodyLarge.weight(.semibold))
      }
      Spacer()
    }
    .padding(.horizontal, 18)
    .padding(.top, SerenityChromeMetrics.sidebarHeaderTopPadding)
    .padding(.bottom, SerenityChromeMetrics.sidebarHeaderBottomPadding)
    .background(SerenityPalette.sidebarHeaderBackground)
    .overlay(alignment: .bottom) {
      Rectangle()
        .fill(SerenityPalette.thinBorder)
        .frame(height: 1)
    }
  }

  private func navRow(_ section: AppSection) -> some View {
    let selected = isSelected(section)
    let hovered = hoveredSection == section

    return Button {
      selectedSection = section
    } label: {
      HStack(spacing: 10) {
        Image(systemName: section.systemImage)
          .frame(width: 18)
          .font(SerenityType.scaledSystem(size: 14, weight: .semibold))

        Text(section.title)
          .font(SerenityType.bodyLarge.weight(.medium))

        Spacer()
      }
      .padding(.horizontal, 12)
      .padding(.vertical, 8)
      .foregroundStyle(selected ? SerenityPalette.textOnInteractiveSurface : SerenityPalette.textSecondary)
      .background(
        RoundedRectangle(cornerRadius: 12, style: .continuous)
          .fill(selected ? SerenityPalette.activeItemBackground : (hovered ? SerenityPalette.panelBackgroundRaised : .clear))
      )
      .overlay(
        RoundedRectangle(cornerRadius: 12, style: .continuous)
          .stroke(hovered && !selected ? SerenityPalette.thinBorder : .clear, lineWidth: 1)
      )
      .contentShape(Rectangle())
    }
    .buttonStyle(.plain)
    .hoverCursor(.pointingHand)
    .onHover { hovering in
      hoveredSection = hovering ? section : nil
    }
  }

  private func isSelected(_ section: AppSection) -> Bool {
    selectedSection == section
  }
}

private extension AppSection {
  var subtitle: String {
    switch self {
    case .home:
      return "Your day at a glance"
    case .actionHub:
      return "Task and project control center"
    case .journal:
      return "Capture notes, mood, and reflections"
    case .goals:
      return "Track progress against measurable targets"
    case .routines:
      return "Tick off today's habits. A day stays open until 3 AM"
    case .review:
      return "Last week against your usual one, with the evidence behind every finding"
    case .projects:
      return "Organize work across active initiatives"
    case .integrations:
      return "Manage external providers and sync health"
    case .standup:
      return "Build today's stand-up from what actually happened, then say it"
    case .settings:
      return "Appearance, AI provider, spend, app lock, and database controls"
    }
  }
}

private enum SerenityContentDensity {
  case regular
  case compact
  case tight
  case phone

  static func from(width: CGFloat) -> SerenityContentDensity {
    // `.tight` was tuned for a narrow Mac window, not a 390pt screen, so the
    // phone gets its own tier rather than the bottom of the desktop ramp.
    if width < 480 {
      return .phone
    }

    if width < 980 {
      return .tight
    }

    if width < 1280 {
      return .compact
    }

    return .regular
  }

  var sectionSpacing: CGFloat {
    switch self {
    case .regular: return 18
    case .compact: return 14
    case .tight: return 12
    case .phone: return 14
    }
  }

  var contentPadding: CGFloat {
    switch self {
    case .regular: return 22
    case .compact: return 18
    case .tight: return 14
    case .phone: return 16
    }
  }

  var contentBottomPadding: CGFloat {
    switch self {
    case .regular: return 12
    case .compact: return 10
    case .tight: return 8
    case .phone: return 12
    }
  }

  /// Deliberately wider than `sectionSpacing`: the title needs to read as the
  /// screen's header, not as the first row of the content.
  var pageHeaderSpacing: CGFloat {
    switch self {
    case .regular: return 38
    case .compact: return 34
    case .tight: return 32
    case .phone: return 20
    }
  }

  var sectionIconContainer: CGFloat {
    switch self {
    case .regular: return 50
    case .compact: return 44
    case .tight: return 40
    case .phone: return 40
    }
  }

  var sectionIconSize: CGFloat {
    switch self {
    case .regular: return 19
    case .compact: return 17
    case .tight: return 15
    case .phone: return 19
    }
  }

  var sectionTitleFont: Font {
    switch self {
    case .regular: return SerenityType.scaledSystem(size: 28, weight: .semibold)
    case .compact: return SerenityType.scaledSystem(size: 24, weight: .semibold)
    case .tight: return SerenityType.scaledSystem(size: 21, weight: .medium)
    case .phone: return SerenityType.scaledSystem(size: 24, weight: .semibold)
    }
  }

  var sectionSubtitleFont: Font {
    switch self {
    case .regular: return SerenityType.scaledSystem(size: 17, weight: .regular)
    case .compact: return SerenityType.scaledSystem(size: 15, weight: .regular)
    case .tight: return SerenityType.scaledSystem(size: 14, weight: .regular)
    case .phone: return SerenityType.scaledSystem(size: 14, weight: .regular)
    }
  }

  var quickCapturePromptHorizontalPadding: CGFloat {
    switch self {
    case .regular: return 24
    case .compact: return 18
    case .tight: return 14
    case .phone: return 14
    }
  }

  var quickCapturePromptVerticalPadding: CGFloat {
    switch self {
    case .regular: return 22
    case .compact: return 18
    case .tight: return 14
    case .phone: return 14
    }
  }

  var quickCaptureEditorFontSize: CGFloat {
    switch self {
    case .regular: return 18
    case .compact: return 17
    case .tight: return 16
    case .phone: return 16
    }
  }

  var quickCaptureEditorPadding: CGFloat {
    switch self {
    case .regular: return 16
    case .compact: return 14
    case .tight: return 12
    case .phone: return 12
    }
  }

  var quickCaptureEditorHeight: CGFloat {
    switch self {
    case .regular: return 156
    case .compact: return 132
    case .tight: return 116
    case .phone: return 92
    }
  }

  var quickCaptureFooterPaddingVertical: CGFloat {
    switch self {
    case .regular: return 12
    case .compact: return 10
    case .tight: return 8
    case .phone: return 8
    }
  }

}

struct SectionView: View {
  @EnvironmentObject private var appState: AppState
  @Environment(\.serenityCompactLayout) private var compactLayout
#if os(iOS)
  @Environment(\.horizontalSizeClass) private var horizontalSizeClass
#endif

  private enum PendingEditorAction {
    case close
    case open(TaskEntity)
  }

  let section: AppSection
  /// False when a phone navigation bar already carries the title beside the back button.
  var showsPageHeader = true

  @State private var editorDraft: TaskEditorDraft?
  @State private var pendingEditorAction: PendingEditorAction?
  @State private var showUnsavedChangesConfirmation = false
  /// The workout routine whose page fills the section.
  @State private var gymRoutineID: String?

  var body: some View {
    presentedSectionContent
      .onChange(of: section) { _, _ in gymRoutineID = nil }
      .confirmationDialog(
        "Save changes before continuing?",
        isPresented: $showUnsavedChangesConfirmation,
        titleVisibility: .visible
      ) {
        Button("Save") {
          let action = pendingEditorAction ?? .close
          Task {
            _ = await saveEditor(then: action)
          }
        }
        Button("Discard Changes", role: .destructive) {
          applyPendingEditorAction()
        }
        Button("Cancel", role: .cancel) {
          pendingEditorAction = nil
        }
      } message: {
        Text("This task has unsaved edits.")
      }
      .animation(.easeInOut(duration: 0.2), value: section)
      .onAppear {
        AppLogger.info("Rendered section: \(section.rawValue)")
        if section == .standup || section == .settings {
          Task {
            await appState.refreshAIWorkflows()
          }
        }

        if [.home, .actionHub, .standup, .journal, .goals, .routines, .review, .projects, .integrations, .settings].contains(section) {
          Task {
            await appState.refreshCoreWorkflowData()
          }
        }
      }
  }

  /// The page title sits outside the scroll view so it reads as the screen's
  /// title rather than as the first thing on it — on the Mac it rises into the
  /// transparent toolbar row, level with the controls parked on the right.
  private var sectionContent: some View {
    GeometryReader { proxy in
      let density = SerenityContentDensity.from(width: proxy.size.width)

      if let gymRoutineID, section == .routines, appState.routine(id: gymRoutineID)?.isWorkout == true {
        // Its panes scroll on their own, so it takes the whole section rather than a place in the scroll view.
        GymPageView(routineId: gymRoutineID) { self.gymRoutineID = nil }
          .padding(.top, Self.headerTopPadding(density))
          .padding(.horizontal, density.contentPadding)
          .padding(.bottom, density.contentPadding)
      } else {
        VStack(alignment: .leading, spacing: 0) {
          if showsPageHeader {
            pageHeader(density: density)
              .padding(.top, Self.headerTopPadding(density))
              .padding(.leading, density.contentPadding)
              .padding(.trailing, density.contentPadding + trailingScrollbarGutter)
              .padding(.bottom, Self.headerScrollGap)
          }

          sectionScrollView(density: density) {
            VStack(alignment: .leading, spacing: density.sectionSpacing) {
              switch section {
              case .home:
                HomeSectionView(density: density, onEditTask: openTaskEditor)
              case .actionHub:
                ActionHubSectionView(onEditTask: openTaskEditor)
              case .journal:
                JournalSectionView()
              case .goals:
                GoalsSectionView()
              case .routines:
                RoutinesSectionView(gymRoutineID: $gymRoutineID)
              case .review:
                WeeklyReviewSectionView()
              case .projects:
                ProjectsSectionView()
              case .integrations:
                IntegrationsSectionView()
              case .standup:
                StandupSectionView()
              case .settings:
                SettingsSectionView()
              }
            }
            .frame(maxWidth: .infinity, alignment: .topLeading)
            .padding(.top, showsPageHeader ? density.pageHeaderSpacing + density.contentPadding - Self.headerScrollGap : 8)
            .padding(.leading, density.contentPadding)
            .padding(.trailing, density.contentPadding + trailingScrollbarGutter)
            .padding(.bottom, density.contentBottomPadding)
          }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
      }
    }
#if os(macOS)
    .ignoresSafeArea(.container, edges: .top)
#endif
  }

  /// Pull to refresh is a phone gesture; the Mac refreshes on section entry.
  @ViewBuilder
  private func sectionScrollView<Content: View>(
    density: SerenityContentDensity,
    @ViewBuilder content: () -> Content
  ) -> some View {
    if compactLayout {
      SerenityThemedScrollView(content: content)
        .scrollDismissesKeyboard(.interactively)
        .refreshable {
          await refreshSection()
        }
    } else {
      SerenityThemedScrollView(content: content)
    }
  }

  @MainActor
  private func refreshSection() async {
    if section == .standup || section == .settings {
      await appState.refreshAIWorkflows()
    }

    if [.home, .actionHub, .standup, .journal, .goals, .review, .projects, .integrations, .settings].contains(section) {
      await appState.refreshCoreWorkflowData()
    }
  }

  @ViewBuilder
  private func pageHeader(density: SerenityContentDensity) -> some View {
    if compactLayout {
      // The phone has no top bar, so search rides with the page title. Help and
      // the theme toggle live in More.
      HStack(alignment: .center, spacing: 8) {
        headerTitle(density: density)

        TopBarButton(symbol: "magnifyingglass", accessibilityLabel: "Search") {
          appState.openGlobalSearch()
        }
        if section == .home {
          TopBarButton(symbol: "ellipsis.circle", accessibilityLabel: "More: routines, stand-up, weekly review, settings") {
            appState.isPhoneMorePresented = true
          }
        }
      }
    } else {
      headerTitle(density: density)
    }
  }

  @ViewBuilder
  private func headerTitle(density: SerenityContentDensity) -> some View {
    if section == .home {
      HomeSectionHeader()
    } else {
      sectionHeader(density: density)
    }
  }

  /// Reserves room for the hover scrollbar, which a phone does not draw, so on
  /// compact the content sits evenly between both edges.
  private var trailingScrollbarGutter: CGFloat {
    compactLayout ? 0 : 14
  }

  /// Most of the gap under the title belongs *inside* the scroll view. The
  /// capture card's halo bleeds well past its bounds and the scroll view clips,
  /// so a boundary sitting close to the card sliced that halo into a hard line.
  private static let headerScrollGap: CGFloat = 10

  private static func headerTopPadding(_ density: SerenityContentDensity) -> CGFloat {
#if os(macOS)
    // Sits the title row on the band the toolbar controls occupy, a hair lower
    // so the glyphs are not flush against the window edge.
    return 16
#else
    return density.contentPadding
#endif
  }

#if os(iOS)
  @ViewBuilder
  private var presentedSectionContent: some View {
    if horizontalSizeClass == .regular {
      sectionContent
        .inspector(isPresented: editorIsPresented) {
          taskEditorContent
            .inspectorColumnWidth(min: 340, ideal: 400, max: 480)
        }
    } else {
      // A sheet rather than a push: the list stays behind the editor, a drag
      // dismisses it, and the tab's own navigationDestination stays free.
      sectionContent
        .sheet(isPresented: editorIsPresented) {
          NavigationStack {
            taskEditorContent
          }
          .presentationDetents([.medium, .large])
          .presentationDragIndicator(.visible)
        }
    }
  }
#else
  private var presentedSectionContent: some View {
    sectionContent
      .inspector(isPresented: editorIsPresented) {
        taskEditorContent
          .inspectorColumnWidth(min: 340, ideal: 400, max: 480)
      }
  }
#endif

  private var editorIsPresented: Binding<Bool> {
    Binding(
      get: { editorDraft != nil },
      set: { presented in
        if !presented {
          requestCloseEditor()
        }
      }
    )
  }

  @ViewBuilder
  private var taskEditorContent: some View {
    if let openDraft = editorDraft {
      TaskEditorView(
        // The inspector lays its content out once more after the draft is
        // cleared, so this binding has to survive the nil rather than trap.
        draft: Binding(
          get: { editorDraft ?? openDraft },
          set: { updated in
            guard editorDraft != nil else { return }
            editorDraft = updated
          }
        ),
        availableProjects: appState.projects.filter { !$0.archived },
        onCancel: requestCloseEditor,
        onSave: {
          await saveEditor(then: .close)
        }
      )
    }
  }

  private func openTaskEditor(_ task: TaskEntity) {
    guard editorDraft?.id != task.id else { return }
    guard editorDraft?.isDirty == true else {
      editorDraft = TaskEditorDraft(task: task)
      return
    }

    pendingEditorAction = .open(task)
    showUnsavedChangesConfirmation = true
  }

  private func requestCloseEditor() {
    guard editorDraft?.isDirty == true else {
      editorDraft = nil
      return
    }

    pendingEditorAction = .close
    showUnsavedChangesConfirmation = true
  }

  @MainActor
  private func saveEditor(then action: PendingEditorAction) async -> Bool {
    guard let draft = editorDraft else { return false }
    let saved = await appState.updateTask(
      id: draft.id,
      title: draft.title,
      description: draft.description,
      priority: draft.priority,
      dueDate: draft.hasDueDate ? draft.dueDate : nil,
      projectID: draft.selectedProjectID,
      tags: draft.savedTags,
      subtasks: draft.savedSubtasks,
      recurring: draft.savedRecurrence
    )

    if saved {
      applyPendingEditorAction(action)
    }
    return saved
  }

  private func applyPendingEditorAction(_ action: PendingEditorAction? = nil) {
    let action = action ?? pendingEditorAction
    pendingEditorAction = nil

    switch action {
    case .close:
      editorDraft = nil
    case .open(let task):
      editorDraft = TaskEditorDraft(task: task)
    case nil:
      break
    }
  }

  private func sectionHeader(density: SerenityContentDensity) -> some View {
    HStack(spacing: 12) {
      ZStack {
        RoundedRectangle(cornerRadius: 12, style: .continuous)
          .fill(SerenityPalette.headerIconBackground)
          .frame(width: density.sectionIconContainer, height: density.sectionIconContainer)
        Image(systemName: section.systemImage)
          .font(SerenityType.scaledSystem(size: density.sectionIconSize, weight: .semibold))
          .foregroundStyle(SerenityPalette.accent)
      }

      // One line: the sidebar already names the section, so the subtitle only
      // restated it. `AppSection.subtitle` still backs Help Center and search.
      if section == .journal {
        VStack(alignment: .leading, spacing: 2) {
          Text(section.title)
            .font(density.sectionTitleFont)
          JournalHeaderSummary()
        }
      } else {
        Text(section.title)
          .font(density.sectionTitleFont)
      }

      Spacer()

      if section == .journal {
        JournalSearchField()
      }
    }
    .padding(.vertical, 4)
  }
}

/// The keys the command menu takes over while it is open. The editor asks
/// before acting on them, so nothing is intercepted when no menu is showing.
enum CaptureCommandMenuKey: Equatable, Sendable {
  case up
  case down
  case complete
  case dismiss
}

#if os(macOS)
private final class QuickCaptureTextView: NSTextView {
  var focusChanged: ((Bool) -> Void)?
  var pastePhotos: (([Data]) -> Void)?

  /// Listed so the Paste command stays enabled when only a picture is on the pasteboard.
  override var readablePasteboardTypes: [NSPasteboard.PasteboardType] {
    super.readablePasteboardTypes + [.png, .tiff, .fileURL]
  }

  /// Text only: pictures and files dropped on the editor belong to the capture card around it.
  override var acceptableDragTypes: [NSPasteboard.PasteboardType] { [.string] }

  override func paste(_ sender: Any?) {
    let photos = CapturePhotoSource.data(on: .general)
    if photos.isEmpty {
      pasteAsPlainText(sender)
    } else {
      pastePhotos?(photos)
    }
  }

  override func becomeFirstResponder() -> Bool {
    let accepted = super.becomeFirstResponder()
    if accepted {
      focusChanged?(true)
    }
    return accepted
  }

  override func resignFirstResponder() -> Bool {
    let accepted = super.resignFirstResponder()
    if accepted {
      focusChanged?(false)
    }
    return accepted
  }
}

private final class QuickCaptureContainerScrollView: NSScrollView {
  override func acceptsFirstMouse(for event: NSEvent?) -> Bool {
    true
  }

  override func resetCursorRects() {
    super.resetCursorRects()
    addCursorRect(bounds, cursor: .iBeam)
  }

  override func mouseDown(with event: NSEvent) {
    NSApp.activate(ignoringOtherApps: true)
    window?.makeKeyAndOrderFront(nil)

    if let textView = documentView as? NSTextView {
      window?.makeFirstResponder(textView)
    }
    super.mouseDown(with: event)
  }
}

private struct QuickCaptureEditor: NSViewRepresentable {
  @Binding var text: String
  @Binding var isFocused: Bool
  let fontSize: CGFloat
  var commandKey: (CaptureCommandMenuKey) -> Bool = { _ in false }
  var pastePhotos: ([Data]) -> Void = { _ in }

  func makeCoordinator() -> Coordinator {
    Coordinator(text: $text, isFocused: $isFocused)
  }

  func makeNSView(context: Context) -> NSScrollView {
    let scrollView = QuickCaptureContainerScrollView()
    scrollView.drawsBackground = false
    scrollView.borderType = .noBorder
    scrollView.hasVerticalScroller = false
    scrollView.autohidesScrollers = true
    scrollView.scrollerStyle = .overlay
    scrollView.backgroundColor = .clear

    let textView = QuickCaptureTextView()
    textView.delegate = context.coordinator
    textView.focusChanged = { focused in
      if context.coordinator.isFocused != focused {
        context.coordinator.isFocused = focused
      }
    }
    textView.string = text
    textView.drawsBackground = false
    textView.isRichText = false
    textView.importsGraphics = false
    textView.usesFindBar = false
    textView.isEditable = true
    textView.isSelectable = true
    textView.isVerticallyResizable = true
    textView.isHorizontallyResizable = false
    textView.minSize = NSSize(width: 0, height: 0)
    textView.maxSize = NSSize(width: CGFloat.greatestFiniteMagnitude, height: CGFloat.greatestFiniteMagnitude)
    textView.autoresizingMask = [.width]
    textView.isContinuousSpellCheckingEnabled = true
    textView.textContainerInset = NSSize(width: 0, height: 0)
    textView.textContainer?.lineFragmentPadding = 0
    textView.textContainer?.widthTracksTextView = true
    textView.textContainer?.containerSize = NSSize(width: 0, height: CGFloat.greatestFiniteMagnitude)
    textView.frame = NSRect(x: 0, y: 0, width: 1, height: 1)
    textView.font = .systemFont(ofSize: SerenityType.scaledSize(fontSize), weight: .regular)
    textView.textColor = NSColor(SerenityPalette.textPrimary)
    textView.insertionPointColor = NSColor(SerenityPalette.textPrimary)
    textView.typingAttributes[.foregroundColor] = NSColor(SerenityPalette.textPrimary)

    scrollView.documentView = textView
    context.coordinator.textView = textView

    return scrollView
  }

  func updateNSView(_ nsView: NSScrollView, context: Context) {
    guard let textView = nsView.documentView as? QuickCaptureTextView else { return }

    context.coordinator.commandKey = commandKey
    textView.pastePhotos = pastePhotos

    let contentSize = nsView.contentView.bounds.size
    let targetHeight = max(contentSize.height, textView.frame.height)
    if textView.frame.width != contentSize.width || textView.frame.height < contentSize.height {
      textView.frame = NSRect(x: 0, y: 0, width: contentSize.width, height: targetHeight)
    }
    textView.textContainer?.containerSize = NSSize(width: contentSize.width, height: CGFloat.greatestFiniteMagnitude)

    if textView.string != text {
      textView.string = text
    }

    textView.font = .systemFont(ofSize: SerenityType.scaledSize(fontSize), weight: .regular)
    textView.textColor = NSColor(SerenityPalette.textPrimary)
    textView.insertionPointColor = NSColor(SerenityPalette.textPrimary)
    textView.typingAttributes[.foregroundColor] = NSColor(SerenityPalette.textPrimary)

    if isFocused {
      if nsView.window?.firstResponder !== textView {
        nsView.window?.makeFirstResponder(textView)
      }
    } else if nsView.window?.firstResponder === textView {
      nsView.window?.makeFirstResponder(nil)
    }
  }

  final class Coordinator: NSObject, NSTextViewDelegate {
    @Binding var text: String
    @Binding var isFocused: Bool
    var commandKey: (CaptureCommandMenuKey) -> Bool = { _ in false }
    weak var textView: QuickCaptureTextView?

    init(text: Binding<String>, isFocused: Binding<Bool>) {
      _text = text
      _isFocused = isFocused
    }

    /// Return completes a highlighted command rather than breaking the line,
    /// which is why the menu closes on Escape the moment it is unwanted.
    func textView(_ textView: NSTextView, doCommandBy selector: Selector) -> Bool {
      let key: CaptureCommandMenuKey?
      switch selector {
      case #selector(NSResponder.moveUp(_:)):
        key = .up
      case #selector(NSResponder.moveDown(_:)):
        key = .down
      case #selector(NSResponder.insertTab(_:)), #selector(NSResponder.insertNewline(_:)):
        key = .complete
      case #selector(NSResponder.cancelOperation(_:)):
        key = .dismiss
      default:
        key = nil
      }
      guard let key else { return false }
      return commandKey(key)
    }

    func textDidChange(_ notification: Notification) {
      guard let textView else { return }
      text = textView.string
    }

    func textDidBeginEditing(_ notification: Notification) {
      isFocused = true
    }

    func textDidEndEditing(_ notification: Notification) {
      isFocused = false
    }
  }
}
#else
private struct QuickCaptureEditor: View {
  @Binding var text: String
  @Binding var isFocused: Bool
  let fontSize: CGFloat
  /// Unread here: the command menu is tapped on iPhone, never keyed.
  var commandKey: (CaptureCommandMenuKey) -> Bool = { _ in false }
  var pastePhotos: ([Data]) -> Void = { _ in }

  @FocusState private var editorFocused: Bool

  var body: some View {
    TextEditor(text: $text)
      .font(SerenityType.scaledSystem(size: fontSize, weight: .regular))
      .foregroundStyle(SerenityPalette.textPrimary)
      .scrollContentBackground(.hidden)
      .focused($editorFocused)
      .onAppear {
        editorFocused = isFocused
      }
      .onChange(of: editorFocused) { _, newValue in
        isFocused = newValue
      }
      .onChange(of: isFocused) { _, newValue in
        editorFocused = newValue
      }
      .toolbar {
        // Without this the software keyboard has no dismiss affordance: the
        // editor accepts newlines, so Return cannot close it.
        ToolbarItemGroup(placement: .keyboard) {
          Spacer()

          Button("Done") {
            editorFocused = false
          }
        }
      }
  }
}
#endif

/// Text only: on the Mac this row sits in the window's toolbar strip, under the Search, Help and
/// Theme buttons, so anything placed at its trailing end is covered by them.
private struct HomeSectionHeader: View {
  @EnvironmentObject private var appState: AppState

  var body: some View {
    let now = Date()
    let plan = TodayBriefing.planItems(tasks: appState.unsnoozedTasks, focusBlocks: appState.focusBlocks(on: now), day: now)
    let reports = appState.goalReports(now: now)
    let behind = reports.first { report in
      if case .behind = report.pace, report.goal.status == .active { return true }
      return false
    }
    let sentence = TodayBriefing.sentence(
      meetings: plan.timed.filter { $0.kind == .calendar }.count,
      focusMinutes: appState.focusBlocks(on: now).filter { $0.status != .done }.reduce(0) { $0 + $1.plannedMinutes },
      behindGoal: behind,
      inboxCount: appState.inboxTasks.count
    )

    HStack(alignment: .firstTextBaseline, spacing: 12) {
      GreetingBlock(now: now, sentence: sentence)
      Spacer(minLength: 0)
    }
    .onGeometryChange(for: CGPoint.self) { $0.frame(in: .global).origin } action: { origin in
      // Only while the sidebar is beside it.
      if origin.x > SerenityChromeMetrics.sidebarMinWidth { appState.todayHeaderOrigin = origin }
    }
  }
}

/// The date, the greeting and one sentence: Today's header, and the lock screen's.
private struct GreetingBlock: View {
  let now: Date
  let sentence: String
  var titleFont = SerenityType.pageTitle

  var body: some View {
    VStack(alignment: .leading, spacing: 4) {
      Text(now.formatted(.dateTime.weekday(.wide).day().month(.wide)).uppercased())
        .font(SerenityType.scaledSystem(size: 11, weight: .semibold))
        .tracking(0.9)
        .foregroundStyle(SerenityPalette.textSecondary)
      Text("\(TodayBriefing.greeting(now: now)).")
        .font(titleFont)
      Text(sentence)
        .font(SerenityType.body)
        .foregroundStyle(SerenityPalette.textSecondary)
        .fixedSize(horizontal: false, vertical: true)
    }
  }
}

/// The drafted-task confirmation for a /slack or /github capture, on Today on both platforms.
struct CaptureDraftPreviewCard: View {
  @EnvironmentObject private var appState: AppState
  let preview: CaptureDraftPreview
  /// Gets the typed line back so a near miss can be re-run.
  var onDiscard: (String) -> Void = { _ in }

  /// The confirmation surface for a command. Always shown, whatever the
  /// confidence: a drafted task is six lines long and cost a round trip, so
  /// reading it before it is written is the point.
  var body: some View {
    VStack(alignment: .leading, spacing: 12) {
      HStack(alignment: .firstTextBaseline) {
        Label(
          preview.drafts.count == 1 ? "Drafted task" : "\(preview.drafts.count) drafted tasks",
          systemImage: preview.kind == .slack ? "number" : "chevron.left.forwardslash.chevron.right"
        )
        .font(SerenityType.sectionTitle)
        .foregroundStyle(SerenityPalette.textPrimary)

        Spacer()

        if !preview.draftedByModel {
          Text("No AI key")
            .font(SerenityType.caption)
            .padding(.horizontal, 8)
            .padding(.vertical, 3)
            .background(SerenityPalette.panelBackgroundRaised, in: Capsule())
            .foregroundStyle(SerenityPalette.textSecondary)
        }
      }

      ForEach(preview.drafts) { draft in
        captureDraftRow(draft)
      }

      HStack(spacing: 8) {
        Spacer()

        Button("Discard") {
          appState.discardPendingCaptureDraft()
          // The typed line comes back so a near miss can be re-run with one word
          // changed rather than pasted again.
          onDiscard(preview.typedText)
        }
        .buttonStyle(SerenitySecondaryButtonStyle())
        .hoverCursor(.pointingHand)

        Button(saveButtonTitle(for: preview)) {
          Task { await appState.savePendingCaptureDraft() }
        }
        .buttonStyle(SerenityPrimaryButtonStyle())
        .hoverCursor(.pointingHand)
      }
    }
    .padding(16)
    .background(SerenityPalette.panelBackground, in: RoundedRectangle(cornerRadius: 12, style: .continuous))
    .overlay(
      RoundedRectangle(cornerRadius: 12, style: .continuous)
        .stroke(SerenityPalette.border, lineWidth: 1)
    )
  }

  /// The badge states which task the draft would write to, so it is also where
  /// that decision is made: a match the user disagrees with becomes its own
  /// task without losing the draft. A draft that matched nothing has no second
  /// shape to offer, so it stays a plain label.
  @ViewBuilder
  private func draftKindControl(_ draft: CaptureDraft) -> some View {
    if draft.matchesExistingTask {
      HStack(spacing: 2) {
        draftKindSegment(.create, in: draft)
        draftKindSegment(.update, in: draft)
      }
      .padding(2)
      .background(SerenityPalette.panelBackground, in: Capsule())
      .overlay(Capsule().stroke(SerenityPalette.thinBorder, lineWidth: 1))
      .accessibilityElement(children: .contain)
      .accessibilityLabel("Save this draft as")
    } else {
      Text("New task")
        .font(SerenityType.caption)
        .padding(.horizontal, 8)
        .padding(.vertical, 3)
        .background(SerenityPalette.headerIconBackground, in: Capsule())
        .foregroundStyle(SerenityPalette.accent)
    }
  }

  private func draftKindSegment(_ kind: CaptureDraftKind, in draft: CaptureDraft) -> some View {
    let selected = draft.resolvedKind == kind

    return Button {
      appState.chooseCaptureDraftKind(kind, forDraftID: draft.id)
    } label: {
      Text(kind == .create ? "New task" : "Update")
        .font(SerenityType.caption)
        .padding(.horizontal, 8)
        .padding(.vertical, 3)
        .foregroundStyle(selected ? SerenityPalette.accent : SerenityPalette.textSecondary)
        .background(selected ? SerenityPalette.headerIconBackground : Color.clear, in: Capsule())
        .contentShape(Capsule())
    }
    .buttonStyle(.plain)
    .hoverCursor(.pointingHand)
    .accessibilityAddTraits(selected ? [.isSelected] : [])
  }

  private func saveButtonTitle(for preview: CaptureDraftPreview) -> String {
    guard preview.drafts.count > 1 else {
      return preview.drafts.first?.resolvedKind == .update ? "Apply update" : "Save task"
    }
    return "Save \(preview.drafts.count) tasks"
  }

  private func captureDraftRow(_ draft: CaptureDraft) -> some View {
    let isUpdate = draft.resolvedKind == .update
    let payload = draft.resolvedPayload
    // A draft saved as new work is not about the task it matched, so nothing
    // below reads from that task any more.
    let target = isUpdate ? draft.targetTaskID.flatMap({ id in appState.tasks.first { $0.id == id } }) : nil

    return VStack(alignment: .leading, spacing: 8) {
      HStack(alignment: .firstTextBaseline, spacing: 8) {
        // One paste can be part-new and part-already-tracked, so the badge sits
        // on every row rather than on the card.
        draftKindControl(draft)

        Text(payload.title ?? target?.title ?? "Untitled")
          .font(SerenityType.bodyLarge.weight(.semibold))
          .foregroundStyle(SerenityPalette.textPrimary)
          .fixedSize(horizontal: false, vertical: true)

        Spacer(minLength: 8)

        if draft.confidence > 0 {
          Text("\(Int(draft.confidence * 100))%")
            .font(SerenityType.caption)
            .foregroundStyle(SerenityPalette.textSecondary)
        }
      }

      let changes = DraftChanges.rows(
        payload: payload,
        isUpdate: isUpdate,
        target: target
      )
      if !changes.isEmpty {
        DraftChangeRowsView(rows: changes)
      }

      if let reason = draft.reason {
        Text(reason)
          .font(SerenityType.body)
          .foregroundStyle(SerenityPalette.textSecondary)
          .fixedSize(horizontal: false, vertical: true)
      }

      if !draft.sourceLabel.isEmpty {
        HStack(spacing: 6) {
          Text("from \(draft.sourceLabel)")
            .font(SerenityType.caption)
            .foregroundStyle(SerenityPalette.textSecondary)

          ForEach(Array(draft.sourceLinks.enumerated()), id: \.offset) { index, link in
            if let url = URL(string: link) {
              Link(destination: url) {
                Text("open\(draft.sourceLinks.count > 1 ? " \(index + 1)" : "")")
                  .font(SerenityType.caption)
                  .foregroundStyle(SerenityPalette.accent)
              }
              .hoverCursor(.pointingHand)
            }
          }
        }
      }
    }
    .frame(maxWidth: .infinity, alignment: .leading)
    .padding(12)
    .background(SerenityPalette.panelBackgroundRaised, in: RoundedRectangle(cornerRadius: 10, style: .continuous))
    .overlay(
      RoundedRectangle(cornerRadius: 10, style: .continuous)
        .stroke(SerenityPalette.thinBorder, lineWidth: 1)
    )
  }
}

/// The low-confidence AI capture to confirm before saving, on Today on both platforms.
struct AIQuickCapturePreviewCard: View {
  @EnvironmentObject private var appState: AppState
  let preview: AIQuickCapturePreview
  var onSaved: () -> Void = {}

  var body: some View {
    VStack(alignment: .leading, spacing: 12) {
      HStack(alignment: .firstTextBaseline) {
        Label(previewTitle(for: preview.classification), systemImage: "sparkles")
          .font(SerenityType.sectionTitle)
          .foregroundStyle(SerenityPalette.textPrimary)

        Spacer()

        Text("\(Int(preview.classification.confidence * 100))%")
          .font(SerenityType.caption)
          .foregroundStyle(SerenityPalette.textSecondary)
      }

      switch preview.classification.kind {
      case .tasks:
        VStack(alignment: .leading, spacing: 8) {
          ForEach(preview.classification.tasks) { task in
            aiQuickCaptureTaskPreviewRow(task)
          }
        }
      case .journal:
        if let journal = preview.classification.journal {
          aiQuickCaptureJournalPreview(journal)
        }
      }

      HStack {
        Spacer()
        Button("Cancel") {
          appState.discardPendingAIQuickCapturePreview()
        }
        .buttonStyle(.borderless)
        .foregroundStyle(SerenityPalette.textSecondary)
        .hoverCursor(.pointingHand)

        Button("Save") {
          Task {
            let saved = await appState.savePendingAIQuickCapturePreview()
            if saved {
              onSaved()
            }
          }
        }
        .buttonStyle(SerenityPrimaryButtonStyle())
        .hoverCursor(.pointingHand)
      }
    }
    .padding(16)
    .background(SerenityPalette.panelBackground, in: RoundedRectangle(cornerRadius: 12, style: .continuous))
    .overlay(
      RoundedRectangle(cornerRadius: 12, style: .continuous)
        .stroke(SerenityPalette.border, lineWidth: 1)
    )
  }

  private func aiQuickCaptureTaskPreviewRow(_ task: AIQuickCaptureTaskDraft) -> some View {
    VStack(alignment: .leading, spacing: 5) {
      HStack(spacing: 8) {
        Image(systemName: "checkmark.circle")
          .foregroundStyle(SerenityPalette.accent)
        Text(task.title)
          .font(SerenityType.bodyLarge)
          .foregroundStyle(SerenityPalette.textPrimary)
          .lineLimit(2)
        Spacer()
        Text(task.priority.rawValue.capitalized)
          .font(SerenityType.caption)
          .foregroundStyle(SerenityPalette.textSecondary)
      }

      let metadata = taskPreviewMetadata(task)
      if !metadata.isEmpty {
        Text(metadata.joined(separator: " · "))
          .font(SerenityType.caption)
          .foregroundStyle(SerenityPalette.textSecondary)
          .lineLimit(2)
      }
    }
    .padding(10)
    .background(SerenityPalette.innerCardBackground, in: RoundedRectangle(cornerRadius: 8, style: .continuous))
  }

  private func aiQuickCaptureJournalPreview(_ journal: AIQuickCaptureJournalDraft) -> some View {
    VStack(alignment: .leading, spacing: 8) {
      if let title = journal.title, !title.isEmpty {
        Text(title)
          .font(SerenityType.bodyLarge)
          .foregroundStyle(SerenityPalette.textPrimary)
      }

      Text(journal.content)
        .font(SerenityType.body)
        .foregroundStyle(SerenityPalette.textSecondary)
        .lineLimit(5)

      let metadata = journalPreviewMetadata(journal)
      if !metadata.isEmpty {
        Text(metadata.joined(separator: " · "))
          .font(SerenityType.caption)
          .foregroundStyle(SerenityPalette.textSecondary)
      }
    }
    .padding(10)
    .background(SerenityPalette.innerCardBackground, in: RoundedRectangle(cornerRadius: 8, style: .continuous))
  }

  private func previewTitle(for classification: AIQuickCaptureClassification) -> String {
    switch classification.kind {
    case .tasks:
      return "Review \(classification.tasks.count) Task\(classification.tasks.count == 1 ? "" : "s")"
    case .journal:
      return "Review Journal Entry"
    }
  }

  private func taskPreviewMetadata(_ task: AIQuickCaptureTaskDraft) -> [String] {
    var metadata: [String] = []
    if let dueDate = task.dueDate {
      metadata.append(HomeSectionView.quickCapturePreviewDateFormatter.string(from: dueDate))
    }
    if let projectName = projectName(for: task.projectId) {
      metadata.append(projectName)
    }
    if !task.tags.isEmpty {
      metadata.append(task.tags.map { "#\($0)" }.joined(separator: " "))
    }
    if !task.subtasks.isEmpty {
      metadata.append("\(task.subtasks.count) subtask\(task.subtasks.count == 1 ? "" : "s")")
    }
    return metadata
  }

  private func journalPreviewMetadata(_ journal: AIQuickCaptureJournalDraft) -> [String] {
    var metadata: [String] = []
    if let mood = journal.mood {
      metadata.append(mood.rawValue.capitalized)
    }
    if !journal.tags.isEmpty {
      metadata.append(journal.tags.map { "#\($0)" }.joined(separator: " "))
    }
    return metadata
  }

  private func projectName(for projectID: String?) -> String? {
    guard let projectID else { return nil }
    return appState.projects.first { $0.id == projectID }?.name
  }
}

private struct HomeSectionView: View {
  let density: SerenityContentDensity
  let onEditTask: (TaskEntity) -> Void

  @EnvironmentObject private var appState: AppState

  @State private var quickCapture = ""
  @State private var submitting = false
  @State private var quickCaptureFocused = false
  @State private var selectedQuickCaptureCredentialID = ""
  @State private var commandInput: CaptureCommandInput = .none
  @State private var commandMenuSelection = 0
  @State private var commandMenuDismissed = false
  @State private var standupPending = 0
  @State private var photos: [CapturePhoto] = []
  @State private var loadingPhotos = false
  @State private var choosingPhotos = false
  @State private var photoDropTargeted = false

  private let nativeQuickCaptureProviderID = "native"
  static let quickCapturePreviewDateFormatter: DateFormatter = {
    let formatter = DateFormatter()
    formatter.dateStyle = .medium
    formatter.timeStyle = .short
    return formatter
  }()

  var body: some View {
    VStack(alignment: .leading, spacing: density.sectionSpacing) {
      quickCaptureCard
      if let preview = appState.pendingCaptureDraft {
        CaptureDraftPreviewCard(preview: preview) { quickCapture = $0 }
      }
      if let preview = appState.pendingAIQuickCapturePreview {
        AIQuickCapturePreviewCard(preview: preview) { quickCapture = "" }
      }
      if let preview = Binding($appState.pendingPhotoCapture) {
        PhotoCaptureReviewCard(preview: preview) {
          quickCapture = ""
          photos = []
        }
      }
      TodayNeedsYouPanel(standupPending: standupPending)
      TodayReviewHighlightCard()
      TodayReviewCheckInCard()
      if density == .regular || density == .compact {
        HStack(alignment: .top, spacing: 18) {
          TodayPlanPanel()
            .frame(maxWidth: .infinity)
          VStack(alignment: .leading, spacing: 18) {
            TodaySuggestedCard()
            TodaySlippingCard(onSplit: onEditTask)
            TodayFocusCard()
            TodayTopThreeCard()
            TodayGoalsCard()
            TodayRoutinesCard()
            TodayShutdownCard()
          }
          .frame(width: 340)
        }
      } else {
        TodayFocusCard()
        TodayTopThreeCard()
        TodaySuggestedCard()
        TodaySlippingCard(onSplit: onEditTask)
        TodayPlanPanel()
        TodayGoalsCard()
        TodayRoutinesCard()
        TodayShutdownCard()
      }
      TodayOverviewView(onEditTask: onEditTask)
    }
    .task(id: appState.tasks.count) {
      standupPending = await appState.standupPendingCount()
    }
    .onChange(of: appState.shouldFocusQuickCapture) { _, requested in
      guard requested else { return }
      quickCaptureFocused = true
      appState.shouldFocusQuickCapture = false
    }
    .onChange(of: quickCapture) { _, text in
      commandInput = CaptureCommandParser.inspect(text)
      commandMenuSelection = 0
      commandMenuDismissed = false
    }
  }

  private var commandPreview: CaptureCommandPreview? {
    guard case .command(let preview) = commandInput else { return nil }
    return preview
  }

  /// The menu is only ever offered for a slash still being spelled, and only
  /// while the field has focus — it is an aid to typing, not a panel.
  private var commandMenuMatches: [CaptureCommandKind] {
    guard case .menu(let query) = commandInput, quickCaptureFocused, !commandMenuDismissed else {
      return []
    }
    return CaptureCommandKind.matching(query)
  }

  private var quickCaptureCard: some View {
    VStack(spacing: 0) {
      ZStack(alignment: .topLeading) {
        RoundedRectangle(cornerRadius: 0)
          .fill(
            LinearGradient(
              colors: [
                SerenityPalette.panelBackgroundRaised.opacity(0.9),
                SerenityPalette.quickCaptureTint,
              ],
              startPoint: .leading,
              endPoint: .trailing
            )
          )

        if quickCapture.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty && !quickCaptureFocused {
          Text("Speak naturally. Example: \"Remind me to call mom tomorrow afternoon.\"")
            .font(SerenityType.bodyLarge)
            .foregroundStyle(SerenityPalette.textSecondary.opacity(0.72))
            .padding(.horizontal, density.quickCapturePromptHorizontalPadding)
            .padding(.vertical, density.quickCapturePromptVerticalPadding)
            .allowsHitTesting(false)
        }

        QuickCaptureEditor(
          text: $quickCapture,
          isFocused: $quickCaptureFocused,
          fontSize: density.quickCaptureEditorFontSize,
          commandKey: handleCommandMenuKey,
          pastePhotos: { data in attachPhotos(data.map { item in { item } }) }
        )
          .padding(density.quickCaptureEditorPadding)
          .frame(height: density.quickCaptureEditorHeight)
      }

      if !photos.isEmpty || loadingPhotos {
        photoStrip
      }

      if let preview = commandPreview {
        captureChipStrip(preview)
      }

      ViewThatFits(in: .horizontal) {
        HStack(alignment: .center, spacing: 12) {
          Text(quickCaptureHelperText)
            .font(SerenityType.body)
            .foregroundStyle(SerenityPalette.textSecondary)

          Spacer()

          quickCaptureProviderDropdown
          photoButton
          voiceCaptureButton
          submitButton
        }

        VStack(alignment: .leading, spacing: 10) {
          Text(quickCaptureHelperText)
            .font(SerenityType.body)
            .foregroundStyle(SerenityPalette.textSecondary)

          HStack {
            Spacer()
            quickCaptureProviderDropdown
            photoButton
            voiceCaptureButton
            submitButton
          }
        }
      }
      .padding(.horizontal, 18)
      .padding(.vertical, density.quickCaptureFooterPaddingVertical)
      .background(
        LinearGradient(
          colors: [
            SerenityPalette.panelBackgroundRaised.opacity(0.92),
            SerenityPalette.quickCaptureTint.opacity(0.72),
          ],
          startPoint: .leading,
          endPoint: .trailing
        )
      )
    }
    .clipShape(RoundedRectangle(cornerRadius: 16, style: .continuous))
    .overlay(
      RoundedRectangle(cornerRadius: 16, style: .continuous)
        .stroke(quickCaptureFocused || photoDropTargeted ? SerenityPalette.accent.opacity(0.7) : SerenityPalette.border.opacity(0.95), lineWidth: 1)
        .allowsHitTesting(false)
    )
    .shadow(color: quickCaptureFocused ? SerenityPalette.captureGlow.opacity(0.42) : SerenityPalette.captureGlow.opacity(0.28), radius: quickCaptureFocused ? 30 : 24)
    .overlay {
      RoundedRectangle(cornerRadius: 16, style: .continuous)
        .stroke(SerenityPalette.highlightStroke, lineWidth: 1)
        .blur(radius: 4)
        .allowsHitTesting(false)
    }
    .overlay(alignment: .topLeading) {
      let matches = commandMenuMatches
      if !matches.isEmpty {
        commandMenu(matches)
          .offset(x: 18, y: 58)
      }
    }
    // The menu hangs past the card, so the card has to outrank the rows below.
    .zIndex(commandMenuMatches.isEmpty ? 0 : 1)
    .animation(.easeInOut(duration: 0.18), value: quickCaptureFocused)
    .onDrop(of: [.image, .fileURL], isTargeted: $photoDropTargeted) { providers in
      attachPhotos(providers.map { provider in { await CapturePhotoSource.data(from: provider) } })
      return true
    }
    .fileImporter(isPresented: $choosingPhotos, allowedContentTypes: [.image], allowsMultipleSelection: true) { result in
      guard case .success(let urls) = result else { return }
      attachPhotos(urls.map { url in { CapturePhotoSource.data(at: url) } })
    }
  }

  private var photoStrip: some View {
    HStack(spacing: 14) {
      ForEach(photos) { photo in
        CapturePhotoThumbnail(photo: photo, size: CGSize(width: 112, height: 84)) {
          photos.removeAll { $0 == photo }
        }
      }
      if loadingPhotos {
        ProgressView()
          .controlSize(.small)
      }
      Spacer(minLength: 0)
    }
    .padding(.horizontal, 18)
    .padding(.vertical, 12)
    .background(
      LinearGradient(
        colors: [
          SerenityPalette.panelBackgroundRaised.opacity(0.9),
          SerenityPalette.quickCaptureTint,
        ],
        startPoint: .leading,
        endPoint: .trailing
      )
    )
    .disabled(submitting)
  }

  private var photoButton: some View {
    Button {
      choosingPhotos = true
    } label: {
      Image(systemName: "photo")
        .font(SerenityType.scaledSystem(size: 12, weight: .semibold))
        .foregroundStyle(SerenityPalette.accent)
        .frame(width: 28, height: 28)
        .background(Circle().fill(SerenityPalette.panelBackgroundRaised))
        .overlay(Circle().stroke(SerenityPalette.thinBorder, lineWidth: 1))
    }
    .buttonStyle(.plain)
    .hoverCursor(.pointingHand)
    .accessibilityLabel("Add a photo")
    .help("Add a photo to read tasks from. You can also paste or drop one.")
  }

  private func attachPhotos(_ sources: [() async -> Data?]) {
    guard !submitting, !loadingPhotos else { return }
    loadingPhotos = true
    let room = CapturePhoto.limit - photos.count
    Task {
      var unreadable = false
      for source in sources.prefix(room) {
        if let data = await source(), let photo = await CapturePhoto.prepare(data) {
          photos.append(photo)
        } else {
          unreadable = true
        }
      }
      loadingPhotos = false
      if unreadable {
        appState.showToast("That file couldn't be opened as a picture")
      } else if sources.count > room {
        appState.showToast("A capture holds up to \(CapturePhoto.limit) photos")
      }
    }
  }

  private func commandMenu(_ matches: [CaptureCommandKind]) -> some View {
    VStack(alignment: .leading, spacing: 2) {
      ForEach(Array(matches.enumerated()), id: \.element) { index, kind in
        Button {
          completeCommand(kind)
        } label: {
          HStack(spacing: 10) {
            Image(systemName: kind.symbolName)
              .font(SerenityType.scaledSystem(size: 12, weight: .semibold))
              .foregroundStyle(SerenityPalette.accent)
              .frame(width: 26, height: 26)
              .background(SerenityPalette.headerIconBackground, in: RoundedRectangle(cornerRadius: 7, style: .continuous))

            VStack(alignment: .leading, spacing: 2) {
              Text(kind.token)
                .font(SerenityType.body.weight(.semibold))
                .foregroundStyle(SerenityPalette.textPrimary)
              Text(kind.summary)
                .font(SerenityType.caption)
                .foregroundStyle(SerenityPalette.textSecondary)
            }

            Spacer(minLength: 0)
          }
          .padding(.horizontal, 10)
          .padding(.vertical, 8)
          .frame(maxWidth: .infinity, alignment: .leading)
          .background(
            index == commandMenuSelection ? SerenityPalette.activeItemBackground : Color.clear,
            in: RoundedRectangle(cornerRadius: 7, style: .continuous)
          )
          .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .hoverCursor(.pointingHand)
      }

#if os(macOS)
      Text("↑↓ choose · Tab complete · Esc dismiss")
        .font(SerenityType.caption)
        .foregroundStyle(SerenityPalette.textSecondary)
        .padding(.horizontal, 10)
        .padding(.top, 7)
        .padding(.bottom, 2)
        .overlay(alignment: .top) {
          Rectangle()
            .fill(SerenityPalette.thinBorder)
            .frame(height: 1)
        }
#endif
    }
    .padding(6)
    .frame(width: 340, alignment: .leading)
    .background(SerenityPalette.panelBackgroundRaised, in: RoundedRectangle(cornerRadius: 10, style: .continuous))
    .overlay(
      RoundedRectangle(cornerRadius: 10, style: .continuous)
        .stroke(SerenityPalette.border, lineWidth: 1)
    )
    .shadow(color: .black.opacity(0.45), radius: 18, y: 10)
  }

  /// Returns true when the menu took the key, which is what stops it reaching
  /// the text. With no menu open every key falls through untouched.
  private func handleCommandMenuKey(_ key: CaptureCommandMenuKey) -> Bool {
    let matches = commandMenuMatches
    guard !matches.isEmpty else { return false }

    switch key {
    case .up:
      commandMenuSelection = (commandMenuSelection - 1 + matches.count) % matches.count
    case .down:
      commandMenuSelection = (commandMenuSelection + 1) % matches.count
    case .complete:
      completeCommand(matches[min(commandMenuSelection, matches.count - 1)])
    case .dismiss:
      commandMenuDismissed = true
    }
    return true
  }

  /// The trailing space matters: it closes the menu and leaves the caret where
  /// a link is about to be pasted.
  private func completeCommand(_ kind: CaptureCommandKind) {
    quickCapture = "\(kind.token) "
    quickCaptureFocused = true
  }

  private enum CaptureChipTone {
    case command
    case resolved
    case refused
    case waiting
  }

  private struct CaptureChip: Identifiable {
    var id: Int
    var text: String
    var tone: CaptureChipTone
    var symbol: String?
  }

  private func captureChips(_ preview: CaptureCommandPreview) -> [CaptureChip] {
    var entries: [(String, CaptureChipTone, String?)] = [
      (preview.kind.token, .command, preview.kind.symbolName)
    ]

    // Past the limit the links stop being worth naming one by one — how many
    // there are is the whole problem.
    if preview.exceedsLimit {
      entries.append(("\(preview.references.count) links", .refused, nil))
    } else {
      entries.append(contentsOf: preview.references.map { ($0.label, .resolved, nil) })
    }
    entries.append(contentsOf: preview.rejections.map { ($0.reason.chipLabel, .refused, nil) })

    if preview.references.isEmpty, preview.rejections.isEmpty, !preview.exceedsLimit {
      if let settled = preview.settledError {
        entries.append((settled.chipLabel, .refused, nil))
      } else {
        entries.append(
          (preview.kind == .slack ? "paste a message link" : "paste a pull request link", .waiting, nil)
        )
      }
    }

    return entries.enumerated().map {
      CaptureChip(id: $0.offset, text: $0.element.0, tone: $0.element.1, symbol: $0.element.2)
    }
  }

  /// What the command was understood to mean, shown while it is still editable.
  /// Every refusal here is one the parser already knew how to make — this is
  /// only the difference between hearing it now and hearing it after a submit.
  private func captureChipStrip(_ preview: CaptureCommandPreview) -> some View {
    VStack(alignment: .leading, spacing: 7) {
      SerenityFlowLayout(spacing: 8) {
        ForEach(captureChips(preview)) { chip in
          captureChipView(chip)
        }

        if preview.contextWordCount > 0 {
          Text("plus \(preview.contextWordCount) word\(preview.contextWordCount == 1 ? "" : "s") of context")
            .font(SerenityType.caption)
            .foregroundStyle(SerenityPalette.textSecondary)
            .padding(.vertical, 4)
        }
      }

      if let message = preview.settledError?.errorDescription {
        Text(message)
          .font(SerenityType.caption)
          .foregroundStyle(Color.red.opacity(0.9))
          .fixedSize(horizontal: false, vertical: true)
      }
    }
    .padding(.horizontal, 18)
    .padding(.vertical, 10)
    .frame(maxWidth: .infinity, alignment: .leading)
    .background(SerenityPalette.panelBackgroundRaised.opacity(0.55))
    .overlay(alignment: .top) {
      Rectangle()
        .fill(SerenityPalette.thinBorder)
        .frame(height: 1)
    }
  }

  private func captureChipView(_ chip: CaptureChip) -> some View {
    HStack(spacing: 5) {
      if let symbol = chip.symbol {
        Image(systemName: symbol)
          .font(SerenityType.scaledSystem(size: 10, weight: .semibold))
      }
      Text(chip.text)
        .font(SerenityType.caption)
    }
    .padding(.horizontal, 9)
    .padding(.vertical, 4)
    .foregroundStyle(chipForeground(chip.tone))
    .background(chipBackground(chip.tone), in: Capsule())
    .overlay(Capsule().stroke(chipBorder(chip.tone), lineWidth: 1))
  }

  private func chipForeground(_ tone: CaptureChipTone) -> Color {
    switch tone {
    case .command:
      return SerenityPalette.accent
    case .resolved:
      return SerenityPalette.textPrimary
    case .refused:
      return Color.red.opacity(0.9)
    case .waiting:
      return SerenityPalette.textSecondary
    }
  }

  private func chipBackground(_ tone: CaptureChipTone) -> Color {
    switch tone {
    case .command:
      return SerenityPalette.headerIconBackground
    case .resolved:
      return SerenityPalette.panelBackgroundRaised
    case .refused:
      return Color.red.opacity(0.14)
    case .waiting:
      return Color.clear
    }
  }

  private func chipBorder(_ tone: CaptureChipTone) -> Color {
    switch tone {
    case .command:
      return SerenityPalette.accent.opacity(0.35)
    case .resolved:
      return SerenityPalette.thinBorder
    case .refused:
      return Color.red.opacity(0.38)
    case .waiting:
      return SerenityPalette.thinBorder
    }
  }

  private var quickCaptureProviderDropdown: some View {
    SerenityDropdownField(
      placeholder: "Provider",
      selection: Binding(
        get: { quickCaptureSelectedCredentialID },
        set: { credentialID in
          selectedQuickCaptureCredentialID = credentialID
          guard credentialID != nativeQuickCaptureProviderID else {
            Task {
              await appState.setAIActiveProvider(nil)
            }
            return
          }
          guard let credential = enabledQuickCaptureCredentials.first(where: { $0.id == credentialID }) else { return }
          Task {
            await appState.setAIActiveProvider(credential.provider)
          }
        }
      ),
      options: quickCaptureCredentialOptions,
      style: .inline
    ) {
      Button {
        appState.setSection(.settings, settingsTab: .aiProvider)
      } label: {
        Label("Manage providers", systemImage: "key")
          .font(SerenityType.caption)
          .frame(maxWidth: .infinity, alignment: .leading)
          .padding(.horizontal, 10)
          .padding(.vertical, 8)
      }
      .buttonStyle(.plain)
      .foregroundStyle(SerenityPalette.accent)
      .hoverCursor(.pointingHand)
    }
    .fixedSize(horizontal: true, vertical: false)
  }

  private var canSubmitQuickCapture: Bool {
    if !photos.isEmpty || loadingPhotos {
      return !submitting && !loadingPhotos && commandPreview == nil && selectedQuickCaptureCredential != nil
    }
    guard !submitting, !quickCapture.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else {
      return false
    }
    guard let preview = commandPreview else { return true }
    return preview.settledError == nil && !preview.references.isEmpty
  }

  private var voiceCaptureButton: some View {
    Button {
      appState.isVoiceCapturePresented = true
    } label: {
      Image(systemName: "mic.fill")
        .font(SerenityType.scaledSystem(size: 12, weight: .semibold))
        .foregroundStyle(SerenityPalette.accent)
        .frame(width: 28, height: 28)
        .background(Circle().fill(SerenityPalette.panelBackgroundRaised))
        .overlay(Circle().stroke(SerenityPalette.thinBorder, lineWidth: 1))
    }
    .buttonStyle(.plain)
    .hoverCursor(.pointingHand)
    .accessibilityLabel("Voice capture")
    .help("Voice capture (Option-Space from any app)")
  }

  private var submitButton: some View {
    Button {
      Task {
        await submitQuickCapture()
      }
    } label: {
      ZStack {
        Circle()
          .fill(canSubmitQuickCapture ? SerenityPalette.primaryActionBackground : SerenityPalette.panelBackgroundRaised)
          .overlay(
            Circle()
              .stroke(canSubmitQuickCapture ? Color.clear : SerenityPalette.thinBorder, lineWidth: 1)
          )

        if submitting {
          ProgressView()
            .controlSize(.small)
            .scaleEffect(0.55)
        } else {
          Image(systemName: "arrow.up")
            .font(SerenityType.scaledSystem(size: 12, weight: .bold))
            .foregroundStyle(canSubmitQuickCapture ? SerenityPalette.primaryActionForeground : SerenityPalette.textSecondary)
        }
      }
      .frame(width: 28, height: 28)
    }
    .buttonStyle(.plain)
    .disabled(!canSubmitQuickCapture)
    .keyboardShortcut(.return, modifiers: .command)
    .help("Capture (Cmd-Return)")
    .accessibilityLabel(submitting ? "Submitting capture" : "Submit capture")
    .hoverCursor(.pointingHand)
    .animation(.easeOut(duration: 0.16), value: canSubmitQuickCapture)
  }

  private func submitQuickCapture() async {
    let text = quickCapture.trimmingCharacters(in: .whitespacesAndNewlines)
    guard !text.isEmpty || !photos.isEmpty else { return }

    submitting = true
    defer { submitting = false }

    if !photos.isEmpty {
      guard let credential = selectedQuickCaptureCredential else { return }
      // The text and photos stay put until the tasks are saved, so the request can be changed and re-sent.
      await appState.submitPhotoCapture(photos, instruction: text, credentialID: credential.id)
      return
    }

    if await appState.submitCapture(text, credentialID: selectedQuickCaptureCredential?.id) {
      quickCapture = ""
    }
  }

  private var quickCaptureHelperText: String {
    if let progress = appState.captureCommandProgress {
      return progress.message
    }
    if !photos.isEmpty {
      if submitting { return "Reading \(photos.count == 1 ? "your photo" : "your photos")…" }
      if commandPreview != nil { return "Remove the photo to use /slack or /github." }
      if selectedQuickCaptureCredential == nil { return "Choose an AI provider to read photos." }
      return "\(photos.count) photo\(photos.count == 1 ? "" : "s") attached. Say what to do with \(photos.count == 1 ? "it" : "them"), then Cmd-Return."
    }
    if let preview = commandPreview {
      return commandHelperText(preview)
    }
    if selectedQuickCaptureCredential != nil {
      return "Write naturally, or paste a link after /slack or /github — Cmd-Return to capture."
    }

    return "Prefix with journal:, or paste a link after /slack or /github — Cmd-Return to capture."
  }

  /// The chips name each link; this line only has to say what pressing send
  /// would set going.
  private func commandHelperText(_ preview: CaptureCommandPreview) -> String {
    guard preview.settledError == nil else { return "Fix the link to capture." }

    let count = preview.references.count
    guard count > 0 else {
      return preview.kind == .slack
        ? "Paste a Slack message link."
        : "Paste a pull request link."
    }

    let noun = preview.kind == .slack ? "Slack thread" : "pull request"
    return "Reads \(count) \(noun)\(count == 1 ? "" : "s") — Cmd-Return to capture."
  }

  private var selectedQuickCaptureCredential: AICredentialEntity? {
    enabledQuickCaptureCredentials.first { $0.id == quickCaptureSelectedCredentialID }
  }

  private var enabledQuickCaptureCredentials: [AICredentialEntity] {
    appState.aiCredentials
      .filter(\.enabled)
      .sorted { lhs, rhs in
        if lhs.priority == rhs.priority {
          return lhs.createdAt < rhs.createdAt
        }
        return lhs.priority < rhs.priority
      }
  }

  private var quickCaptureSelectedCredentialID: String {
    if selectedQuickCaptureCredentialID == nativeQuickCaptureProviderID {
      return nativeQuickCaptureProviderID
    }

    if enabledQuickCaptureCredentials.contains(where: { $0.id == selectedQuickCaptureCredentialID }) {
      return selectedQuickCaptureCredentialID
    }

    if let activeProvider = appState.aiSettings.activeProvider,
       let activeCredential = enabledQuickCaptureCredentials.first(where: { $0.provider == activeProvider }) {
      return activeCredential.id
    }

    return enabledQuickCaptureCredentials.first?.id ?? nativeQuickCaptureProviderID
  }

  private var quickCaptureCredentialOptions: [SerenityDropdownOption<String>] {
    [
      SerenityDropdownOption(
        value: nativeQuickCaptureProviderID,
        title: "Native",
        subtitle: "Create tasks and journal entries locally",
        systemImage: "macwindow",
        tint: SerenityPalette.accent
      )
    ] + enabledQuickCaptureCredentials.map { credential in
      SerenityDropdownOption(
        value: credential.id,
        title: providerTitle(credential.provider),
        subtitle: "\(credential.name) · \(effectiveModel(for: credential))",
        systemImage: providerIcon(credential.provider),
        tint: providerTint(credential.provider)
      )
    }
  }

  private func effectiveModel(for credential: AICredentialEntity) -> String {
    if let modelPreference = credential.modelPreference?.trimmingCharacters(in: .whitespacesAndNewlines), !modelPreference.isEmpty {
      return modelPreference
    }

    switch credential.provider {
    case .openai:
      if let preferred = appState.aiSettings.preferredModels?.openai, !preferred.isEmpty {
        return preferred
      }
    case .gemini:
      if let preferred = appState.aiSettings.preferredModels?.gemini, !preferred.isEmpty {
        return preferred
      }
    case .anthropic:
      if let preferred = appState.aiSettings.preferredModels?.anthropic, !preferred.isEmpty {
        return preferred
      }
    case .nvidia:
      if let preferred = appState.aiSettings.preferredModels?.nvidia, !preferred.isEmpty {
        return preferred
      }
    case .custom:
      break
    }

    let resolved = AIProviderModelCatalog.defaultModel(
      for: credential.provider,
      verifiedModels: AIProviderModelCatalog.verifiedModels(inMetadata: credential.metadataJSON)
    )
    return resolved.isEmpty ? "Default model" : resolved
  }

  private func providerTitle(_ provider: AICredentialProvider) -> String {
    switch provider {
    case .openai:
      return "OpenAI"
    case .gemini:
      return "Gemini"
    case .anthropic:
      return "Anthropic"
    case .nvidia:
      return "NVIDIA NIM"
    case .custom:
      return "Custom"
    }
  }

  private func providerIcon(_ provider: AICredentialProvider) -> String {
    switch provider {
    case .openai:
      return "sparkles"
    case .gemini:
      return "diamond.fill"
    case .anthropic:
      return "brain.head.profile"
    case .nvidia:
      return "cpu.fill"
    case .custom:
      return "globe"
    }
  }

  private func providerTint(_ provider: AICredentialProvider) -> Color {
    switch provider {
    case .openai:
      return SerenityPalette.accent
    case .gemini:
      return .purple
    case .anthropic:
      return .orange
    case .nvidia:
      return .green
    case .custom:
      return .teal
    }
  }
}

/// The integrations page is a registry: one table, one row per service, and a
/// service's settings open in place rather than in a card of their own further
/// down the page.
struct IntegrationsSectionView: View {
  @EnvironmentObject private var appState: AppState
  @Environment(\.serenityCompactLayout) private var compactLayout

  private enum Service: String, CaseIterable, Identifiable {
    case google
    case github
    case slack
    case iCloud

    var id: String { rawValue }
  }

  @State private var githubToken = ""
  @State private var githubDisplayName = ""
  @State private var isConnectingGoogle = false
  /// One panel at a time — two open rows stop reading as a table.
  @State private var expandedService: Service?
  @State private var showDiagnostics = false

  private static let accountColumn: CGFloat = 170
  private static let lastSyncColumn: CGFloat = 104
  private static let controlColumn: CGFloat = 116
  private static let rowIcon: CGFloat = 32
  private static let settingsLabelColumn: CGFloat = 118
  /// Settings line up under the service name, not under its icon.
  private static let panelIndent: CGFloat = 16 + rowIcon + 12

  private var isGoogleConfigured: Bool {
    appState.googleCalendarConfigured
  }

  private var rowDetailFont: Font {
    SerenityType.scaledSystem(size: 13)
  }

  var body: some View {
    VStack(alignment: .leading, spacing: 16) {
      summaryBar
      registryCard
      diagnosticsCard
    }
    .task {
      await appState.refreshIntegrationDiagnostics()
    }
  }

  // MARK: - Summary

  @ViewBuilder
  private var summaryBar: some View {
    if compactLayout {
      VStack(alignment: .leading, spacing: 10) {
        summaryLine
        syncAllButton
      }
    } else {
      HStack(spacing: 12) {
        summaryLine
        Spacer(minLength: 12)
        syncAllButton
      }
    }
  }

  private var summaryLine: some View {
    HStack(spacing: 8) {
      Circle()
        .fill(overallTint)
        .frame(width: 7, height: 7)

      Text("\(activeServiceCount) of \(Service.allCases.count) services active")
        .font(SerenityType.body.weight(.medium))
        .foregroundStyle(SerenityPalette.textPrimary)

      Text("·")
        .font(SerenityType.body)
        .foregroundStyle(SerenityPalette.textSecondary.opacity(0.5))

      Text(lastSyncSummary)
        .font(SerenityType.body)
        .foregroundStyle(SerenityPalette.textSecondary)
        .lineLimit(1)
    }
  }

  private var syncAllButton: some View {
    Button {
      Task { await appState.syncIntegrationsNow() }
    } label: {
      HStack(spacing: 6) {
        if appState.integrationSyncInProgress {
          ProgressView().controlSize(.small)
        } else {
          Image(systemName: "arrow.triangle.2.circlepath")
        }
        Text(appState.integrationSyncInProgress ? "Syncing" : "Sync all")
      }
    }
    .buttonStyle(SerenitySecondaryButtonStyle())
    .hoverCursor(.pointingHand)
    .disabled(appState.integrationSyncInProgress)
  }

  private var activeServiceCount: Int {
    var count = 0
    if appState.googleIntegrationState.connected, appState.googleIntegrationState.syncEnabled {
      count += 1
    }
    if !appState.githubIntegrationState.tokens.isEmpty, appState.githubIntegrationState.syncEnabled {
      count += 1
    }
    if appState.slackIntegrationState.connected, appState.slackIntegrationState.syncEnabled {
      count += 1
    }
    if iCloudIsAvailable {
      count += 1
    }
    return count
  }

  private var iCloudIsAvailable: Bool {
    switch appState.iCloudSyncState {
    case .unavailable, .failed:
      return false
    default:
      return true
    }
  }

  private var needsAttention: Bool {
    if appState.googleIntegrationState.lastError != nil { return true }
    if appState.githubIntegrationState.lastError != nil { return true }
    if appState.slackIntegrationState.lastError != nil { return true }
    return !iCloudIsAvailable
  }

  private var overallTint: Color {
    if needsAttention {
      return .orange
    }
    return activeServiceCount > 0 ? .green : SerenityPalette.textSecondary
  }

  private var lastSyncSummary: String {
    let recents = [
      appState.googleIntegrationState.lastSyncAt,
      appState.githubIntegrationState.lastSyncAt,
      appState.slackIntegrationState.lastSyncAt
    ].compactMap { $0 }

    if appState.integrationSyncInProgress {
      return "Syncing now..."
    }
    if let mostRecent = recents.max() {
      if abs(mostRecent.timeIntervalSinceNow) < 60 {
        return "Last synced just now"
      }
      return "Last synced \(relativeSync(mostRecent))"
    }
    return "Never synced"
  }

  /// A sync that finished seconds ago formats as "in 0s", which reads as a
  /// scheduled future pass rather than one that just landed.
  private func relativeSync(_ date: Date?) -> String {
    guard let date else { return "Never" }
    let now = Date()
    guard abs(date.timeIntervalSince(now)) >= 60 else { return "Just now" }
    let formatter = RelativeDateTimeFormatter()
    formatter.unitsStyle = .abbreviated
    return formatter.localizedString(for: date, relativeTo: now)
  }

  // MARK: - Registry

  private var registryCard: some View {
    VStack(alignment: .leading, spacing: 0) {
      if !compactLayout {
        columnHeader
        Divider().overlay(SerenityPalette.thinBorder)
      }

      googleRow
      rowDivider
      githubRow
      rowDivider
      slackRow
      rowDivider
      iCloudRow
    }
    .background(SerenityPalette.panelBackground)
    .clipShape(RoundedRectangle(cornerRadius: 14, style: .continuous))
    .overlay(
      RoundedRectangle(cornerRadius: 14, style: .continuous)
        .stroke(SerenityPalette.border, lineWidth: 1)
    )
  }

  private var columnHeader: some View {
    HStack(spacing: 12) {
      Text("Service")
        .frame(maxWidth: .infinity, alignment: .leading)
      Text("Account")
        .frame(width: Self.accountColumn, alignment: .leading)
      Text("Last sync")
        .frame(width: Self.lastSyncColumn, alignment: .leading)
      Color.clear
        .frame(width: Self.controlColumn, height: 1)
    }
    .font(SerenityType.scaledSystem(size: 11, weight: .semibold))
    .tracking(0.6)
    .textCase(.uppercase)
    .foregroundStyle(SerenityPalette.textSecondary)
    .padding(.horizontal, 16)
    .frame(height: 36)
  }

  private var rowDivider: some View {
    Divider()
      .overlay(SerenityPalette.thinBorder)
      .padding(.leading, 16)
  }

  private func serviceRow<Trailing: View>(
    service: Service,
    name: String,
    icon: String,
    tint: Color,
    detail: String,
    detailIsProblem: Bool = false,
    account: String,
    lastSync: String,
    canExpand: Bool,
    @ViewBuilder trailing: () -> Trailing
  ) -> some View {
    HStack(spacing: 12) {
      serviceIcon(systemName: icon, accent: tint)

      VStack(alignment: .leading, spacing: 2) {
        Text(name)
          .font(SerenityType.bodyLarge.weight(.semibold))
          .foregroundStyle(SerenityPalette.textPrimary)

        Text(detail)
          .font(rowDetailFont)
          .foregroundStyle(detailIsProblem ? Color.red.opacity(0.85) : SerenityPalette.textSecondary)
          .fixedSize(horizontal: false, vertical: true)

        if compactLayout {
          Text("\(account) · \(lastSync)")
            .font(rowDetailFont)
            .foregroundStyle(SerenityPalette.textSecondary)
        }
      }

      Spacer(minLength: 12)

      if !compactLayout {
        Text(account)
          .font(SerenityType.bodyMedium)
          .foregroundStyle(SerenityPalette.textSecondary)
          .lineLimit(1)
          .truncationMode(.middle)
          .frame(width: Self.accountColumn, alignment: .leading)

        Text(lastSync)
          .font(SerenityType.bodyMedium)
          .foregroundStyle(SerenityPalette.textSecondary)
          .lineLimit(1)
          .frame(width: Self.lastSyncColumn, alignment: .leading)
      }

      HStack(spacing: 10) {
        trailing()
        disclosureButton(for: service, name: name, enabled: canExpand)
      }
      .frame(width: compactLayout ? nil : Self.controlColumn, alignment: .trailing)
    }
    .padding(.horizontal, 16)
    .padding(.vertical, 12)
    .frame(minHeight: 66)
  }

  @ViewBuilder
  private func disclosureButton(for service: Service, name: String, enabled: Bool) -> some View {
    if enabled {
      let isOpen = expandedService == service
      Button {
        withAnimation(.easeOut(duration: 0.16)) {
          expandedService = isOpen ? nil : service
        }
      } label: {
        Image(systemName: "chevron.right")
          .font(SerenityType.scaledSystem(size: 12, weight: .semibold))
          .foregroundStyle(SerenityPalette.textSecondary)
          .rotationEffect(.degrees(isOpen ? 90 : 0))
          .frame(width: 26, height: 26)
          .background(
            RoundedRectangle(cornerRadius: 7, style: .continuous)
              .fill(isOpen ? SerenityPalette.inputBackgroundHover : Color.clear)
          )
          .contentShape(Rectangle())
      }
      .buttonStyle(.plain)
      .hoverCursor(.pointingHand)
      .accessibilityLabel(Text(isOpen ? "Hide \(name) settings" : "Show \(name) settings"))
    }
  }

  private func serviceIcon(systemName: String, accent: Color) -> some View {
    ZStack {
      RoundedRectangle(cornerRadius: 9, style: .continuous)
        .fill(accent.opacity(0.18))
        .frame(width: Self.rowIcon, height: Self.rowIcon)
      Image(systemName: systemName)
        .font(SerenityType.scaledSystem(size: 14, weight: .semibold))
        .foregroundStyle(accent)
    }
  }

  private func syncToggle(_ label: String, isOn: Binding<Bool>) -> some View {
    Toggle(label, isOn: isOn)
      .serenitySwitch()
      .labelsHidden()
  }

  // MARK: - Settings panels

  private func settingsPanel<Content: View>(@ViewBuilder content: () -> Content) -> some View {
    VStack(alignment: .leading, spacing: 0) {
      Divider().overlay(SerenityPalette.thinBorder)

      VStack(alignment: .leading, spacing: 14) {
        content()
      }
      .padding(.vertical, 16)
      .padding(.trailing, 16)
      .padding(.leading, compactLayout ? 16 : Self.panelIndent)
      .frame(maxWidth: .infinity, alignment: .leading)
      .background(SerenityPalette.innerCardBackground)
    }
  }

  @ViewBuilder
  private func settingsRow<Content: View>(
    _ label: String,
    alignment: VerticalAlignment = .center,
    @ViewBuilder content: () -> Content
  ) -> some View {
    if compactLayout {
      VStack(alignment: .leading, spacing: 6) {
        Text(label)
          .font(rowDetailFont)
          .foregroundStyle(SerenityPalette.textSecondary)
        content()
      }
      .frame(maxWidth: .infinity, alignment: .leading)
    } else {
      HStack(alignment: alignment, spacing: 16) {
        Text(label)
          .font(rowDetailFont)
          .foregroundStyle(SerenityPalette.textSecondary)
          .frame(width: Self.settingsLabelColumn, alignment: .trailing)
        content()
        Spacer(minLength: 0)
      }
    }
  }

  /// A disconnect is the one action here that loses data, so it sits below a
  /// rule at the end of the panel rather than beside the row's switch.
  private func panelFooter(title: String, action: @escaping () -> Void) -> some View {
    VStack(alignment: .leading, spacing: 12) {
      Divider().overlay(SerenityPalette.thinBorder)

      HStack {
        Spacer(minLength: 0)
        Button(role: .destructive, action: action) {
          Text(title)
            .font(SerenityType.bodyMedium)
            .foregroundStyle(Color.red.opacity(0.85))
            .padding(.horizontal, 12)
            .padding(.vertical, 7)
            .frame(minHeight: compactLayout ? SerenityTouchMetrics.minimumTarget : 0)
            .background(
              RoundedRectangle(cornerRadius: 10, style: .continuous)
                .stroke(Color.red.opacity(0.35), lineWidth: 1)
            )
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .hoverCursor(.pointingHand)
      }
    }
    .padding(.top, 2)
  }

  // MARK: - Google Calendar

  private var googleRow: some View {
    let state = appState.googleIntegrationState

    return VStack(alignment: .leading, spacing: 0) {
      serviceRow(
        service: .google,
        name: "Google Calendar",
        icon: "calendar",
        tint: Color(red: 0.26, green: 0.52, blue: 0.96),
        detail: googleDetail,
        detailIsProblem: state.lastError != nil || !isGoogleConfigured,
        account: state.connected ? (state.userEmail ?? "Connected") : "Not connected",
        lastSync: relativeSync(state.lastSyncAt),
        canExpand: state.connected
      ) {
        if state.connected {
          syncToggle("Google Calendar sync", isOn: Binding(
            get: { appState.googleIntegrationState.syncEnabled },
            set: { enabled in
              Task { await appState.setGoogleIntegrationSyncEnabled(enabled) }
            }
          ))
        } else {
          Button {
            Task { await connectGoogle() }
          } label: {
            HStack(spacing: 6) {
              if isConnectingGoogle {
                ProgressView().controlSize(.small)
              }
              Text(isConnectingGoogle ? "Connecting" : "Connect")
            }
          }
          .buttonStyle(SerenityPrimaryButtonStyle())
          .hoverCursor(.pointingHand)
          .disabled(!isGoogleConfigured || isConnectingGoogle)
        }
      }

      if expandedService == .google {
        settingsPanel {
          settingsRow("Account") {
            Text(state.userEmail ?? "Connected")
              .font(SerenityType.bodyMedium)
              .foregroundStyle(SerenityPalette.textPrimary)
          }

          settingsRow("Imports", alignment: .top) {
            Text("Events on your primary calendar become tasks on the day they happen.")
              .font(rowDetailFont)
              .foregroundStyle(SerenityPalette.textSecondary)
              .fixedSize(horizontal: false, vertical: true)
              .frame(maxWidth: 460, alignment: .leading)
          }

          panelFooter(title: "Disconnect Google Calendar") {
            Task { await appState.disconnectGoogleIntegration() }
          }
        }
      }
    }
  }

  private var googleDetail: String {
    if let error = appState.googleIntegrationState.lastError {
      return error
    }
    if !isGoogleConfigured {
      return "Google Sign-In is not configured for this build"
    }
    return "Calendar events become tasks"
  }

  @MainActor
  private func connectGoogle() async {
    AppLogger.info("connectGoogle tapped: isGoogleConfigured=\(isGoogleConfigured)")
    guard isGoogleConfigured else {
      AppLogger.error("connectGoogle: not configured — showing error")
      appState.showError(
        title: "Google is not configured",
        message: "Set GOOGLE_CLIENT_ID, GOOGLE_REVERSED_CLIENT_ID, and the matching URL scheme in the app build settings."
      )
      return
    }

    isConnectingGoogle = true
    defer {
      AppLogger.info("connectGoogle: clearing isConnectingGoogle (defer)")
      isConnectingGoogle = false
    }

    await appState.connectGoogleIntegration()
    AppLogger.info("connectGoogle: connectGoogleIntegration returned")
  }

  // MARK: - GitHub

  private var githubRow: some View {
    let state = appState.githubIntegrationState

    return VStack(alignment: .leading, spacing: 0) {
      serviceRow(
        service: .github,
        name: "GitHub",
        icon: "chevron.left.forwardslash.chevron.right",
        tint: Color(red: 0.55, green: 0.55, blue: 0.60),
        detail: githubDetail,
        detailIsProblem: state.lastError != nil,
        account: githubAccount,
        lastSync: relativeSync(state.lastSyncAt),
        canExpand: true
      ) {
        if !state.tokens.isEmpty {
          syncToggle("GitHub sync", isOn: Binding(
            get: { appState.githubIntegrationState.syncEnabled },
            set: { enabled in
              Task { await appState.setGitHubIntegrationSyncEnabled(enabled) }
            }
          ))
        }
      }

      if expandedService == .github {
        settingsPanel { githubSettings }
      }
    }
  }

  private var githubDetail: String {
    if let error = appState.githubIntegrationState.lastError {
      return error
    }
    let count = appState.githubIntegrationState.tokens.count
    guard count > 0 else {
      return "Add a personal access token to connect"
    }
    return "Pull requests and issues become tasks"
  }

  private var githubAccount: String {
    let tokens = appState.githubIntegrationState.tokens
    guard let leading = tokens.first(where: { $0.isActive }) ?? tokens.first else {
      return "No token"
    }
    if tokens.count > 1 {
      return "@\(leading.username) +\(tokens.count - 1)"
    }
    return "@\(leading.username)"
  }

  @ViewBuilder
  private var githubSettings: some View {
    settingsRow("New token", alignment: .top) {
      VStack(alignment: .leading, spacing: 8) {
        SecureField("Personal access token", text: $githubToken)
          .textFieldStyle(.plain)
          .serenityInputField()

        TextField("Display name (optional)", text: $githubDisplayName)
          .textFieldStyle(.plain)
          .serenityInputField()

        Text("Needs the repo scope, generated at github.com/settings/tokens.")
          .font(rowDetailFont)
          .foregroundStyle(SerenityPalette.textSecondary)
          .fixedSize(horizontal: false, vertical: true)

        Button("Add Token") {
          Task {
            await appState.addGitHubIntegrationToken(
              token: githubToken,
              displayName: githubDisplayName.isEmpty ? nil : githubDisplayName
            )
            githubToken = ""
            githubDisplayName = ""
          }
        }
        .buttonStyle(SerenityPrimaryButtonStyle())
        .hoverCursor(.pointingHand)
        .disabled(githubToken.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
      }
      .frame(maxWidth: 420, alignment: .leading)
    }

    if !appState.githubIntegrationState.tokens.isEmpty {
      settingsRow("Tokens", alignment: .top) {
        VStack(alignment: .leading, spacing: 8) {
          ForEach(appState.githubIntegrationState.tokens) { token in
            githubTokenRow(token)
          }
        }
        .frame(maxWidth: 420, alignment: .leading)
      }
    }
  }

  private func githubTokenRow(_ token: GitHubTokenRecord) -> some View {
    HStack(spacing: 12) {
      VStack(alignment: .leading, spacing: 2) {
        Text(token.displayName)
          .font(SerenityType.bodyMedium)
          .foregroundStyle(SerenityPalette.textPrimary)
        Text("@\(token.username) • \(token.maskedToken)")
          .font(rowDetailFont)
          .foregroundStyle(SerenityPalette.textSecondary)
      }

      Spacer(minLength: 12)

      syncToggle("\(token.displayName) active", isOn: Binding(
        get: { token.isActive },
        set: { _ in
          Task { await appState.toggleGitHubIntegrationToken(id: token.id) }
        }
      ))

      Button("Remove", role: .destructive) {
        Task { await appState.removeGitHubIntegrationToken(id: token.id) }
      }
      .buttonStyle(.borderless)
      .foregroundStyle(Color.red.opacity(0.85))
      .hoverCursor(.pointingHand)
    }
    .padding(12)
    .background(SerenityPalette.panelBackground, in: RoundedRectangle(cornerRadius: 10, style: .continuous))
  }

  // MARK: - Slack

  private var slackRow: some View {
    let state = appState.slackIntegrationState

    return VStack(alignment: .leading, spacing: 0) {
      serviceRow(
        service: .slack,
        name: "Slack",
        icon: "number",
        tint: Color(red: 0.36, green: 0.19, blue: 0.56),
        detail: slackDetail,
        detailIsProblem: state.lastError != nil || !appState.slackConfigured,
        account: state.teamName ?? (state.connected ? "Connected" : "Not connected"),
        lastSync: relativeSync(state.lastSyncAt),
        canExpand: state.connected
      ) {
        if state.connected {
          syncToggle("Slack sync", isOn: Binding(
            get: { appState.slackIntegrationState.syncEnabled },
            set: { enabled in
              Task { await appState.setSlackIntegrationSyncEnabled(enabled) }
            }
          ))
        } else {
          Button("Connect") {
            Task { await appState.connectSlackIntegration() }
          }
          .buttonStyle(SerenityPrimaryButtonStyle())
          .hoverCursor(.pointingHand)
          .disabled(!appState.slackConfigured)
        }
      }

      if expandedService == .slack {
        settingsPanel { slackSettings }
      }
    }
  }

  private var slackDetail: String {
    if !appState.slackConfigured {
      return "Add SLACK_CLIENT_ID to the app configuration to enable Slack"
    }
    if let error = appState.slackIntegrationState.lastError {
      return error
    }
    guard appState.slackIntegrationState.connected else {
      return "Channel messages become task proposals"
    }
    let pending = appState.slackProposals.count
    if pending > 0 {
      return "\(pending) proposal\(pending == 1 ? "" : "s") waiting to review"
    }
    let watched = appState.slackChannelsWatched
    if watched > 0 {
      return "Watching \(watched) channel\(watched == 1 ? "" : "s")"
    }
    return "Channel messages become task proposals"
  }

  @ViewBuilder
  private var slackSettings: some View {
    settingsRow("Include", alignment: .top) {
      VStack(alignment: .leading, spacing: 8) {
        Toggle("Messages sent with @here or @channel", isOn: Binding(
          get: { appState.slackRelevanceSettings.includeBroadcastMentions },
          set: { value in
            var settings = appState.slackRelevanceSettings
            settings.includeBroadcastMentions = value
            appState.setSlackRelevanceSettings(settings)
          }
        ))

        Toggle("Messages from bots and apps", isOn: Binding(
          get: { appState.slackRelevanceSettings.includeBotMessages },
          set: { value in
            var settings = appState.slackRelevanceSettings
            settings.includeBotMessages = value
            appState.setSlackRelevanceSettings(settings)
          }
        ))
      }
      .font(SerenityType.bodyMedium)
    }

    settingsRow("Check every") {
      Picker("", selection: Binding(
        get: { appState.slackPollIntervalMinutes },
        set: { appState.setSlackPollIntervalMinutes($0) }
      )) {
        Text("5 minutes").tag(5)
        Text("15 minutes").tag(15)
        Text("30 minutes").tag(30)
        Text("1 hour").tag(60)
      }
      .labelsHidden()
      .pickerStyle(.menu)
      .frame(width: 140)
    }

    settingsRow("Privacy", alignment: .top) {
      HStack(alignment: .top, spacing: 9) {
        Image(systemName: "lock.fill")
          .font(SerenityType.scaledSystem(size: 12, weight: .semibold))
          .foregroundStyle(SerenityPalette.accent)
        Text("Serenity reads the channels you belong to, and only while the app is open. It never requests access to your direct messages.")
          .font(rowDetailFont)
          .foregroundStyle(SerenityPalette.textSecondary)
          .fixedSize(horizontal: false, vertical: true)
      }
      .frame(maxWidth: 460, alignment: .leading)
    }

    panelFooter(title: "Disconnect Slack") {
      Task { await appState.disconnectSlackIntegration() }
    }
  }

  // MARK: - iCloud

  private var iCloudRow: some View {
    VStack(alignment: .leading, spacing: 0) {
      serviceRow(
        service: .iCloud,
        name: "iCloud Sync",
        icon: iCloudSyncIcon,
        tint: iCloudSyncTint,
        detail: iCloudRowDetail,
        detailIsProblem: !iCloudIsAvailable,
        account: "iCloud",
        lastSync: iCloudLastSync,
        canExpand: true
      ) {
        EmptyView()
      }

      if expandedService == .iCloud {
        settingsPanel {
          settingsRow("Status", alignment: .top) {
            Text(iCloudSyncDetail)
              .font(rowDetailFont)
              .foregroundStyle(SerenityPalette.textSecondary)
              .fixedSize(horizontal: false, vertical: true)
              .frame(maxWidth: 460, alignment: .leading)
          }

          settingsRow("Sync") {
            Button {
              appState.triggerICloudSync()
            } label: {
              if isICloudSyncing {
                HStack(spacing: 6) {
                  ProgressView().controlSize(.small)
                  Text("Syncing")
                }
              } else {
                Label(iCloudSyncButtonTitle, systemImage: iCloudSyncButtonIcon)
              }
            }
            .buttonStyle(SerenitySecondaryButtonStyle())
            .hoverCursor(.pointingHand)
            .disabled(isICloudSyncing)
          }
        }
      }
    }
  }

  private var iCloudRowDetail: String {
    switch appState.iCloudSyncState {
    case .idle, .succeeded:
      return "Tasks, projects, journal entries, goals and routines across devices"
    case .syncing:
      return "Uploading local changes and checking for updates"
    case .unavailable(let reason):
      return reason
    case .failed(let message):
      return message
    }
  }

  private var iCloudLastSync: String {
    switch appState.iCloudSyncState {
    case .succeeded(let syncedAt, _, _):
      return relativeSync(syncedAt)
    case .syncing:
      return "Syncing"
    default:
      return "—"
    }
  }

  private var iCloudSyncDetail: String {
    switch appState.iCloudSyncState {
    case .idle:
      return "Ready to sync tasks, projects, journal entries, goals, routines and focus sessions."
    case .syncing:
      return "Uploading local changes and checking for updates from iCloud."
    case .succeeded(let syncedAt, let pending, let setAside):
      let skipped = setAside == 0 ? "" : " \(setAside) change(s) from iCloud could not be applied."
      return "Last synced \(relativeSync(syncedAt)). Pending changes: \(pending).\(skipped)"
    case .unavailable(let reason):
      return reason
    case .failed(let message):
      return message
    }
  }

  private var iCloudSyncTint: Color {
    switch appState.iCloudSyncState {
    case .succeeded:
      return .green
    case .failed:
      return .red
    case .unavailable:
      return .orange
    case .syncing:
      return SerenityPalette.accent
    case .idle:
      return SerenityPalette.textSecondary
    }
  }

  private var iCloudSyncIcon: String {
    switch appState.iCloudSyncState {
    case .succeeded:
      return "checkmark.icloud.fill"
    case .failed:
      return "exclamationmark.icloud.fill"
    case .unavailable:
      return "icloud.slash"
    case .syncing:
      return "icloud.and.arrow.up"
    case .idle:
      return "icloud"
    }
  }

  private var iCloudSyncButtonTitle: String {
    switch appState.iCloudSyncState {
    case .failed, .unavailable:
      return "Retry Sync"
    default:
      return "Sync Now"
    }
  }

  private var iCloudSyncButtonIcon: String {
    switch appState.iCloudSyncState {
    case .failed, .unavailable:
      return "arrow.clockwise"
    default:
      return "arrow.triangle.2.circlepath"
    }
  }

  private var isICloudSyncing: Bool {
    if case .syncing = appState.iCloudSyncState {
      return true
    }
    return false
  }

  // MARK: - Diagnostics

  /// These lines were being computed on every sync and shown nowhere. When an
  /// integration quietly does nothing, they are the difference between a bug
  /// and a workspace that simply had nothing to say.
  private var diagnosticsCard: some View {
    VStack(alignment: .leading, spacing: 0) {
      Button {
        showDiagnostics.toggle()
        if showDiagnostics {
          Task { await appState.refreshIntegrationDiagnostics() }
        }
      } label: {
        HStack(spacing: 10) {
          Text("Diagnostics")
            .font(SerenityType.bodyMedium)
            .foregroundStyle(SerenityPalette.textPrimary)
          Text("Last pass, per service")
            .font(rowDetailFont)
            .foregroundStyle(SerenityPalette.textSecondary)
          Spacer(minLength: 8)
          Image(systemName: "chevron.right")
            .font(SerenityType.scaledSystem(size: 12, weight: .semibold))
            .foregroundStyle(SerenityPalette.textSecondary)
            .rotationEffect(.degrees(showDiagnostics ? 90 : 0))
        }
        .padding(.horizontal, 16)
        .frame(minHeight: 52)
        .contentShape(Rectangle())
      }
      .buttonStyle(.plain)
      .hoverCursor(.pointingHand)

      if showDiagnostics {
        Divider().overlay(SerenityPalette.thinBorder)

        VStack(alignment: .leading, spacing: 4) {
          ForEach(appState.integrationDiagnosticsLines, id: \.self) { line in
            Text(line)
              .font(SerenityType.body.monospaced())
              .foregroundStyle(SerenityPalette.textSecondary)
              .textSelection(.enabled)
              .frame(maxWidth: .infinity, alignment: .leading)
          }
        }
        .padding(16)
      }
    }
    .background(SerenityPalette.panelBackground)
    .clipShape(RoundedRectangle(cornerRadius: 14, style: .continuous))
    .overlay(
      RoundedRectangle(cornerRadius: 14, style: .continuous)
        .stroke(SerenityPalette.border, lineWidth: 1)
    )
  }
}


private func tagsIncludingPendingInput(_ tags: [String], input: String) -> [String] {
  let pendingTag = input.trimmingCharacters(in: .whitespacesAndNewlines)
  guard !pendingTag.isEmpty, !tags.contains(pendingTag) else { return tags }
  return tags + [pendingTag]
}

/// One field a draft would change, rendered as before → after so a mis-targeted
/// update is visible before it is applied rather than after.
struct DraftChangeRow: Identifiable {
  let id = UUID()
  let label: String
  let before: String?
  let after: String
}

/// Shared by the Slack review inbox and the Home draft card. A second, subtly
/// different diff renderer is how two surfaces start disagreeing about what a
/// change looks like.
enum DraftChanges {
  static func rows(
    payload: SlackProposalPayload,
    isUpdate: Bool,
    target: TaskEntity?
  ) -> [DraftChangeRow] {
    var rows: [DraftChangeRow] = []

    if isUpdate, let title = payload.title, title != target?.title {
      rows.append(DraftChangeRow(label: "Title", before: target?.title, after: title))
    }

    if let dueDate = payload.dueDate {
      rows.append(
        DraftChangeRow(label: "Due", before: target?.dueDate.map(stamp), after: stamp(dueDate))
      )
    }

    if let priority = payload.priority, priority != target?.priority {
      rows.append(
        DraftChangeRow(
          label: "Priority",
          before: target?.priority.rawValue.capitalized,
          after: priority.rawValue.capitalized
        )
      )
    }

    switch payload.statusChange {
    case .completed:
      rows.append(DraftChangeRow(label: "Status", before: target == nil ? nil : "Open", after: "Done"))
    case .reopened:
      rows.append(DraftChangeRow(label: "Status", before: target == nil ? nil : "Done", after: "Open"))
    case .none:
      break
    }

    if !payload.subtasks.isEmpty {
      rows.append(
        DraftChangeRow(
          label: "Subtasks",
          before: nil,
          after: payload.subtasks.joined(separator: ", ")
        )
      )
    }

    if let description = payload.description, !isUpdate {
      rows.append(DraftChangeRow(label: "Notes", before: nil, after: description))
    }

    return rows
  }

  static func stamp(_ date: Date) -> String {
    let formatter = DateFormatter()
    formatter.locale = Locale(identifier: "en_US_POSIX")
    formatter.dateFormat = "EEE d MMM yyyy"
    return formatter.string(from: date)
  }
}

struct DraftChangeRowsView: View {
  let rows: [DraftChangeRow]

  var body: some View {
    VStack(alignment: .leading, spacing: 4) {
      ForEach(rows) { row in
        HStack(alignment: .firstTextBaseline, spacing: 6) {
          Text(row.label)
            .font(SerenityType.caption)
            .foregroundStyle(SerenityPalette.textSecondary)
            .frame(width: 66, alignment: .leading)

          if let before = row.before {
            Text(before)
              .font(SerenityType.body)
              .foregroundStyle(SerenityPalette.textSecondary)
              .strikethrough()
            Image(systemName: "arrow.right")
              .font(SerenityType.caption)
              .foregroundStyle(SerenityPalette.textSecondary)
          }

          Text(row.after)
            .font(SerenityType.body)
            .foregroundStyle(SerenityPalette.textPrimary)
            .fixedSize(horizontal: false, vertical: true)
        }
      }
    }
  }
}

/// The review queue. Nothing Slack proposes reaches a task until a card here
/// is accepted.
struct SlackProposalInboxView: View {
  @EnvironmentObject private var appState: AppState
  @Environment(\.serenityCompactLayout) private var compactLayout

  var body: some View {
    VStack(alignment: .leading, spacing: 16) {
      header

      if appState.slackProposals.isEmpty {
        emptyState
      } else {
        ScrollView {
          LazyVStack(alignment: .leading, spacing: 12) {
            ForEach(appState.slackProposals) { proposal in
              card(for: proposal)
            }
          }
          .padding(.bottom, 8)
        }
      }
    }
    .padding(compactLayout ? 16 : 24)
    .frame(minWidth: compactLayout ? nil : 520, minHeight: compactLayout ? nil : 420)
    .background(SerenityPalette.windowBackground)
  }

  private var header: some View {
    HStack(alignment: .firstTextBaseline, spacing: 8) {
      Label("From Slack", systemImage: "number")
        .font(SerenityType.sectionTitle)
        .foregroundStyle(SerenityPalette.textPrimary)

      Spacer()

      if !appState.slackProposals.isEmpty {
        Button("Dismiss all") {
          Task { await appState.dismissAllSlackProposals() }
        }
        .buttonStyle(.borderless)
        .foregroundStyle(SerenityPalette.textSecondary)
        .hoverCursor(.pointingHand)
      }
    }
  }

  private var emptyState: some View {
    VStack(alignment: .leading, spacing: 6) {
      Text("Nothing waiting")
        .font(SerenityType.bodyLarge)
        .foregroundStyle(SerenityPalette.textPrimary)
      Text(lastLookedSummary)
        .font(SerenityType.body)
        .foregroundStyle(SerenityPalette.textSecondary)
    }
    .frame(maxWidth: .infinity, alignment: .leading)
    .padding(20)
    .background(SerenityPalette.panelBackground, in: RoundedRectangle(cornerRadius: 12, style: .continuous))
    .overlay(
      RoundedRectangle(cornerRadius: 12, style: .continuous)
        .stroke(SerenityPalette.border, lineWidth: 1)
    )
  }

  /// A quiet workspace is the normal state, so say when Serenity last looked
  /// rather than leaving a blank panel that reads as broken.
  private var lastLookedSummary: String {
    guard appState.slackIntegrationState.connected else {
      return "Connect Slack in Integrations to start seeing proposals here."
    }
    guard let lastSyncAt = appState.slackIntegrationState.lastSyncAt else {
      return "Serenity has not checked Slack yet."
    }

    let formatter = RelativeDateTimeFormatter()
    formatter.unitsStyle = .abbreviated
    return "Serenity last checked \(formatter.localizedString(for: lastSyncAt, relativeTo: Date()))."
  }

  private func card(for proposal: SlackProposal) -> some View {
    let target = proposal.targetTaskID.flatMap { id in appState.tasks.first(where: { $0.id == id }) }

    return VStack(alignment: .leading, spacing: 10) {
      HStack(alignment: .firstTextBaseline, spacing: 8) {
        Text(proposal.kind == .create ? "New task" : "Update")
          .font(SerenityType.caption)
          .padding(.horizontal, 8)
          .padding(.vertical, 3)
          .background(SerenityPalette.headerIconBackground, in: Capsule())
          .foregroundStyle(SerenityPalette.accent)

        Text(proposal.payload.title ?? target?.title ?? "Untitled")
          .font(SerenityType.bodyLarge.weight(.semibold))
          .foregroundStyle(SerenityPalette.textPrimary)

        Spacer(minLength: 8)

        Text("\(Int(proposal.confidence * 100))%")
          .font(SerenityType.caption)
          .foregroundStyle(SerenityPalette.textSecondary)
      }

      let changes = DraftChanges.rows(
        payload: proposal.payload,
        isUpdate: proposal.kind == .update,
        target: target
      )
      if !changes.isEmpty {
        DraftChangeRowsView(rows: changes)
      }

      if let reason = proposal.reason {
        Text(reason)
          .font(SerenityType.body)
          .foregroundStyle(SerenityPalette.textSecondary)
          .fixedSize(horizontal: false, vertical: true)
      }

      sourceLine(for: proposal)

      HStack(spacing: 8) {
        Spacer()

        Button("Dismiss") {
          Task { await appState.dismissSlackProposal(id: proposal.id) }
        }
        .buttonStyle(SerenitySecondaryButtonStyle())
        .hoverCursor(.pointingHand)

        Button("Accept") {
          Task { await appState.acceptSlackProposal(id: proposal.id) }
        }
        .buttonStyle(SerenityPrimaryButtonStyle())
        .hoverCursor(.pointingHand)
      }
    }
    .padding(16)
    .background(SerenityPalette.panelBackground, in: RoundedRectangle(cornerRadius: 12, style: .continuous))
    .overlay(
      RoundedRectangle(cornerRadius: 12, style: .continuous)
        .stroke(SerenityPalette.border, lineWidth: 1)
    )
  }

  /// The excerpt is what earns trust, and the permalink is the one tap that
  /// settles any doubt about it.
  private func sourceLine(for proposal: SlackProposal) -> some View {
    VStack(alignment: .leading, spacing: 4) {
      Text("\u{201C}\(proposal.source.excerpt)\u{201D}")
        .font(SerenityType.body)
        .foregroundStyle(SerenityPalette.textSecondary)
        .lineLimit(3)
        .fixedSize(horizontal: false, vertical: true)

      HStack(spacing: 6) {
        Text("#\(proposal.source.channelName) · \(proposal.source.author) · \(DraftChanges.stamp(proposal.source.sentAt))")
          .font(SerenityType.caption)
          .foregroundStyle(SerenityPalette.textSecondary)

        if let permalink = proposal.source.permalink, let url = URL(string: permalink) {
          Link("Open in Slack", destination: url)
            .font(SerenityType.caption)
            .hoverCursor(.pointingHand)
        }
      }
    }
    .padding(10)
    .frame(maxWidth: .infinity, alignment: .leading)
    .background(SerenityPalette.innerCardBackground, in: RoundedRectangle(cornerRadius: 8, style: .continuous))
  }

}

private struct ActionHubSectionView: View {
  @EnvironmentObject private var appState: AppState
  @Environment(\.serenityCompactLayout) private var compactLayout
  let onEditTask: (TaskEntity) -> Void

  private enum HubTab: String, CaseIterable, Identifiable {
    case tasks
    case projects
    case calendar

    var id: String { rawValue }

    var title: String {
      switch self {
      case .tasks:
        return "Tasks"
      case .projects:
        return "Projects"
      case .calendar:
        return "Calendar"
      }
    }
  }

  private typealias TaskListFilter = ActionHubTaskFilter

  /// Tasks read best grouped by how soon they matter rather than as one flat
  /// due-date sort.
  private enum DueBucket: String, CaseIterable, Identifiable {
    case overdue
    case today
    case thisWeek
    case later
    case someday

    var id: String { rawValue }

    var title: String {
      switch self {
      case .overdue:
        return "Overdue"
      case .today:
        return "Today"
      case .thisWeek:
        return "This week"
      case .later:
        return "Later"
      case .someday:
        return "Someday"
      }
    }

    static func containing(_ task: TaskEntity, calendar: Calendar = .current) -> DueBucket {
      guard let dueDate = task.dueDate else { return .someday }

      let today = calendar.startOfDay(for: Date())
      let dueDay = calendar.startOfDay(for: dueDate)

      if dueDay < today {
        return task.completed ? .today : .overdue
      }
      if dueDay == today {
        return .today
      }

      let daysOut = calendar.dateComponents([.day], from: today, to: dueDay).day ?? 0
      return daysOut <= 7 ? .thisWeek : .later
    }
  }

  @State private var activeTab: HubTab = .tasks
  @State private var taskFilter: TaskListFilter = .active
  @State private var searchQuery = ""
  @State private var showQuickAddForm = false

  @State private var newTaskTitle = ""
  @State private var newTaskDescription = ""
  @State private var newTaskTags: [String] = []
  @State private var newTaskTagInput = ""
  @State private var newTaskProjectID = ""
  @State private var newTaskPriority: TaskPriority = .medium
  @State private var includeDueDate = false
  @State private var dueDate = Date()
  @State private var calendarVisibleMonth = Calendar.current.startOfMonth(for: Date())
  @State private var selectedCalendarDate = Calendar.current.startOfDay(for: Date())
  @State private var expandedTaskID: String?
  @State private var showQuickProjectCreator = false
  @FocusState private var searchFocused: Bool
  @State private var quickProjectName = ""
  @State private var quickProjectDescription = ""
  @State private var quickProjectColor: Color = ProjectColorCodec.fallbackColor
  @State private var showProjectCreator = false
  @State private var newProjectName = ""
  @State private var newProjectDescription = ""
  @State private var newProjectColor: Color = ProjectColorCodec.fallbackColor
  @State private var editingProject: ProjectEntity?
  @State private var projectPendingDeletion: ProjectEntity?
  @State private var openSwipeTaskID: String?
  @State private var taskPendingDeletion: TaskEntity?
  @State private var showSlackInbox = false

  var body: some View {
    VStack(alignment: .leading, spacing: 16) {
      tabSelector

      if !appState.slackProposals.isEmpty {
        slackProposalBanner
      }

      switch activeTab {
      case .tasks:
        tasksView
      case .projects:
        projectsView
      case .calendar:
        calendarView
      }
    }
    .sheet(isPresented: $showSlackInbox) {
      SlackProposalInboxView()
        .environmentObject(appState)
    }
    .onChange(of: appState.shouldFocusSectionSearch) { _, requested in
      guard requested else { return }
      activeTab = .tasks
      searchFocused = true
      appState.shouldFocusSectionSearch = false
    }
    .onAppear(perform: applyRequestedFilter)
    .onChange(of: appState.requestedActionHubFilter) { _, _ in applyRequestedFilter() }
  }

  private func applyRequestedFilter() {
    guard let filter = appState.requestedActionHubFilter else { return }
    activeTab = .tasks
    taskFilter = filter
    searchQuery = ""
    appState.requestedActionHubFilter = nil
  }

  private var slackProposalBanner: some View {
    let count = appState.slackProposals.count

    return Button {
      showSlackInbox = true
    } label: {
      HStack(spacing: 12) {
        ZStack {
          RoundedRectangle(cornerRadius: 8, style: .continuous)
            .fill(SerenityPalette.headerIconBackground)
            .frame(width: 32, height: 32)
          Image(systemName: "number")
            .font(SerenityType.scaledSystem(size: 15, weight: .semibold))
            .foregroundStyle(SerenityPalette.accent)
        }

        VStack(alignment: .leading, spacing: 2) {
          Text(count == 1 ? "1 Slack item needs a decision" : "\(count) Slack items need a decision")
            .font(SerenityType.bodyLarge.weight(.semibold))
            .foregroundStyle(SerenityPalette.textPrimary)
          Text("Nothing reaches your tasks until you accept it")
            .font(SerenityType.caption)
            .foregroundStyle(SerenityPalette.textSecondary)
        }

        Spacer(minLength: 8)

        Text("Review")
          .font(SerenityType.bodyMedium)
          .foregroundStyle(SerenityPalette.accent)
      }
      .padding(12)
      .frame(maxWidth: .infinity, alignment: .leading)
      .background(SerenityPalette.panelBackground, in: RoundedRectangle(cornerRadius: 12, style: .continuous))
      .overlay(
        RoundedRectangle(cornerRadius: 12, style: .continuous)
          .stroke(SerenityPalette.border, lineWidth: 1)
      )
    }
    .buttonStyle(.plain)
    .hoverCursor(.pointingHand)
  }

  private var tabSelector: some View {
    HStack(spacing: 8) {
      ForEach(HubTab.allCases) { tab in
        Button(tab.title) {
          activeTab = tab
        }
        .buttonStyle(SerenityPillButtonStyle(selected: activeTab == tab))
          .hoverCursor(.pointingHand)
      }
    }
    .padding(6)
    .background(SerenityPalette.panelBackground, in: RoundedRectangle(cornerRadius: 14, style: .continuous))
    .overlay(
      RoundedRectangle(cornerRadius: 14, style: .continuous)
        .stroke(SerenityPalette.thinBorder, lineWidth: 1)
    )
    .frame(maxWidth: 420, alignment: .leading)
  }

  private var tasksView: some View {
    let tasks = displayedTasks

    return VStack(alignment: .leading, spacing: 16) {
      quickAddPanel

      if compactLayout {
        // Side by side these squeeze the field to a few characters and wrap the
        // pill labels onto two lines, so the phone gets a row each.
        taskSearchField

        ScrollView(.horizontal, showsIndicators: false) {
          HStack(spacing: 8) {
            taskFilterPills
          }
          .padding(.horizontal, 1)
        }
      } else {
        HStack(spacing: 12) {
          taskSearchField

          Spacer(minLength: 8)

          taskFilterPills
        }
      }

      if !appState.selectedTaskIDs.isEmpty {
        selectionBar
      }

      if tasks.isEmpty {
        emptyListState
      } else {
        LazyVStack(spacing: 0) {
          ForEach(groupedTasks, id: \.bucket.id) { group in
            bucketHeader(group.bucket, count: group.tasks.count)

            ForEach(Array(group.tasks.enumerated()), id: \.element.id) { index, task in
              swipeableTaskRow(task)
                .overlay(alignment: .bottom) {
                  if index < group.tasks.count - 1 {
                    Rectangle()
                      .fill(SerenityPalette.thinBorder)
                      .frame(height: 1)
                  }
                }
            }
          }
        }
        .background(SerenityPalette.panelBackground, in: taskListShape)
        .overlay(taskListShape.stroke(SerenityPalette.border, lineWidth: 1))
        .clipShape(taskListShape)
        .simultaneousGesture(closeSwipeOnScrollGesture)
      }
    }
    .confirmationDialog(
      "Delete \(taskPendingDeletion?.title ?? "this task")?",
      isPresented: Binding(
        get: { taskPendingDeletion != nil },
        set: { if !$0 { taskPendingDeletion = nil } }
      ),
      titleVisibility: .visible
    ) {
      Button("Delete", role: .destructive) {
        guard let task = taskPendingDeletion else { return }
        taskPendingDeletion = nil
        Task { await appState.deleteTask(id: task.id) }
      }
      Button("Cancel", role: .cancel) {
        taskPendingDeletion = nil
      }
    } message: {
      Text("This cannot be undone.")
    }
  }

  /// Swipe is a phone gesture; the Mac row keeps its hover affordances.
  @ViewBuilder
  private func swipeableTaskRow(_ task: TaskEntity) -> some View {
#if os(iOS)
    if compactLayout {
      taskRow(task)
        .serenitySwipeActions(
          rowID: task.id,
          openRowID: $openSwipeTaskID,
          actions: [
            SerenitySwipeAction(
              id: "complete",
              title: task.completed ? "Undo" : "Done",
              systemImage: task.completed ? "arrow.uturn.backward" : "checkmark",
              tint: .green
            ) {
              Task { await appState.toggleTaskCompletion(id: task.id) }
            },
            SerenitySwipeAction(
              id: "delete",
              title: "Delete",
              systemImage: "trash",
              tint: .red
            ) {
              taskPendingDeletion = task
            },
          ]
        )
    } else {
      taskRow(task)
    }
#else
    taskRow(task)
#endif
  }

  /// A vertical drag is a scroll, and a scroll closes whatever is open.
  private var closeSwipeOnScrollGesture: some Gesture {
    DragGesture(minimumDistance: 12)
      .onChanged { value in
        guard openSwipeTaskID != nil else { return }
        guard abs(value.translation.height) > abs(value.translation.width) else { return }
        withAnimation(.easeOut(duration: 0.18)) {
          openSwipeTaskID = nil
        }
      }
  }


  private var taskSearchField: some View {
    HStack(spacing: 8) {
      Image(systemName: "magnifyingglass")
        .foregroundStyle(SerenityPalette.textSecondary)
      TextField("Search tasks, projects, or tags...", text: $searchQuery)
        .textFieldStyle(.plain)
        .font(SerenityType.scaledSystem(size: 17, weight: .regular))
        .focused($searchFocused)
    }
    .padding(.horizontal, 14)
    .padding(.vertical, 12)
    .background(SerenityPalette.panelBackgroundRaised, in: RoundedRectangle(cornerRadius: 14, style: .continuous))
    .overlay(
      RoundedRectangle(cornerRadius: 14, style: .continuous)
        .stroke(SerenityPalette.thinBorder, lineWidth: 1)
    )
  }

  @ViewBuilder
  private var taskFilterPills: some View {
    ForEach(TaskListFilter.allCases) { filter in
      Button(filter.title) {
        taskFilter = filter
      }
      .buttonStyle(SerenityPillButtonStyle(selected: taskFilter == filter))
      .hoverCursor(.pointingHand)
      .fixedSize(horizontal: true, vertical: false)
    }
  }

  private func bucketHeader(_ bucket: DueBucket, count: Int) -> some View {
    HStack(spacing: 8) {
      Text(bucket.title)
        .font(SerenityType.caption.weight(.semibold))
        .tracking(0.6)
        .foregroundStyle(bucket == .overdue ? Color.red.opacity(0.9) : SerenityPalette.textSecondary)
      Text("\(count)")
        .font(SerenityType.caption)
        .foregroundStyle(SerenityPalette.textSecondary.opacity(0.8))
      Spacer()
    }
    .padding(.horizontal, 14)
    .padding(.top, 12)
    .padding(.bottom, 6)
    .background(SerenityPalette.panelBackgroundRaised.opacity(0.45))
  }

  /// Only mounted while a selection exists, so the list is not permanently
  /// topped with two disabled buttons.
  private var selectionBar: some View {
    HStack(spacing: 8) {
      Text("\(appState.selectedTaskIDs.count) selected")
        .font(SerenityType.bodyMedium)
        .foregroundStyle(SerenityPalette.textSecondary)

      Spacer()

      Button("Complete") {
        Task { await appState.markSelectedTasksCompleted() }
      }
      .buttonStyle(SerenitySecondaryButtonStyle())
      .hoverCursor(.pointingHand)

      Button("Delete", role: .destructive) {
        Task { await appState.deleteSelectedTasks() }
      }
      .buttonStyle(SerenitySecondaryButtonStyle())
      .hoverCursor(.pointingHand)

      Button("Clear") {
        appState.clearTaskSelection()
      }
      .buttonStyle(.plain)
      .font(SerenityType.bodyMedium)
      .foregroundStyle(SerenityPalette.accent)
      .hoverCursor(.pointingHand)
    }
    .padding(.horizontal, 14)
    .padding(.vertical, 10)
    .background(SerenityPalette.panelBackgroundRaised, in: RoundedRectangle(cornerRadius: 12, style: .continuous))
    .overlay(
      RoundedRectangle(cornerRadius: 12, style: .continuous)
        .stroke(SerenityPalette.thinBorder, lineWidth: 1)
    )
    .transition(.move(edge: .top).combined(with: .opacity))
  }

  @ViewBuilder
  private var emptyListState: some View {
    let completed = appState.tasks.filter(\.completed).count

    switch taskFilter {
    case .active where completed > 0:
      SerenityEmptyState(
        icon: "checkmark.circle",
        title: "Nothing active",
        message: "Every task is done."
      ) {
        Button("Show \(completed) completed") {
          taskFilter = .completed
        }
        .buttonStyle(SerenitySecondaryButtonStyle())
        .hoverCursor(.pointingHand)
      }
    case .inbox:
      SerenityEmptyState(
        icon: "tray",
        title: "Inbox is clear",
        message: "Captured tasks land here until they get a date or are kept for someday."
      )
    default:
      SerenityEmptyState(
        icon: "magnifyingglass",
        title: "No matches",
        message: "No tasks match the current filter or search."
      )
    }
  }

  private var taskListShape: RoundedRectangle {
    RoundedRectangle(cornerRadius: 14, style: .continuous)
  }

  private var isSelecting: Bool {
    !appState.selectedTaskIDs.isEmpty
  }

  private var quickAddPanel: some View {
    VStack(alignment: .leading, spacing: 10) {
      if showQuickAddForm {
        TextField("Task title", text: $newTaskTitle)
          .textFieldStyle(.plain)
          .serenityInputField()

        TaskMarkdownDescriptionField(text: $newTaskDescription)

        SerenityTagInputField(tags: $newTaskTags, inputText: $newTaskTagInput)

        HStack(alignment: .top, spacing: 12) {
          VStack(alignment: .leading, spacing: 6) {
            Text("Project")
              .font(SerenityType.caption)
              .foregroundStyle(SerenityPalette.textSecondary)
            SerenityDropdownField(
              placeholder: "No project",
              selection: $newTaskProjectID,
              options: projectDropdownOptions
            ) {
              Divider()
                .overlay(SerenityPalette.thinBorder)
              Button {
                showQuickProjectCreator = true
              } label: {
                HStack(spacing: 8) {
                  Image(systemName: "plus.circle.fill")
                    .foregroundStyle(SerenityPalette.accent)
                  Text("Create new project")
                    .font(SerenityType.bodyMedium)
                    .foregroundStyle(SerenityPalette.textPrimary)
                  Spacer(minLength: 0)
                }
                .padding(.horizontal, 10)
                .padding(.vertical, 8)
              }
              .buttonStyle(.plain)
              .hoverCursor(.pointingHand)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
          }

          VStack(alignment: .leading, spacing: 6) {
            Text("Priority")
              .font(SerenityType.caption)
              .foregroundStyle(SerenityPalette.textSecondary)
            SerenityDropdownField(
              placeholder: "Priority",
              selection: $newTaskPriority,
              options: priorityDropdownOptions
            )
            .frame(maxWidth: .infinity, alignment: .leading)
          }
        }
        .frame(maxWidth: .infinity)

        if showQuickProjectCreator {
          quickProjectCreator
        }

        HStack(spacing: 12) {
          Toggle("Due date", isOn: $includeDueDate)
            .serenitySwitch()
            .frame(maxWidth: 120, alignment: .leading)

          if includeDueDate {
            DueDateSelectionField(selection: $dueDate)
              .frame(maxWidth: 280, alignment: .leading)
          }

          Spacer(minLength: 0)
        }

        HStack {
          Button("Create Task") {
            let title = newTaskTitle
            let description = newTaskDescription
            let tags = tagsIncludingPendingInput(newTaskTags, input: newTaskTagInput)
            let projectID = newTaskProjectID.isEmpty ? nil : newTaskProjectID
            let priority = newTaskPriority
            let taskDueDate = includeDueDate ? dueDate : nil

            Task {
              let created = await appState.createTask(
                title: title,
                priority: priority,
                dueDate: taskDueDate,
                tags: tags,
                subtaskTitles: [],
                description: description,
                projectID: projectID
              )

              guard created else { return }
              newTaskTitle = ""
              newTaskDescription = ""
              newTaskTags = []
              newTaskTagInput = ""
              newTaskProjectID = ""
              searchQuery = ""
              taskFilter = .active
              includeDueDate = false
              resetQuickProjectForm()
              showQuickProjectCreator = false
              showQuickAddForm = false
            }
          }
          .buttonStyle(SerenityPrimaryButtonStyle())
          .hoverCursor(.pointingHand)
          .disabled(newTaskTitle.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)

          Button("Cancel") {
            newTaskTags = []
            newTaskTagInput = ""
            resetQuickProjectForm()
            showQuickProjectCreator = false
            showQuickAddForm = false
          }
          .buttonStyle(SerenitySecondaryButtonStyle())
          .hoverCursor(.pointingHand)
        }
      } else {
        Button {
          showQuickAddForm = true
        } label: {
          HStack(spacing: 10) {
            Image(systemName: "plus")
              .font(SerenityType.scaledSystem(size: 13, weight: .semibold))
            Text("Add a task")
              .font(SerenityType.bodyMedium)
            Spacer()
          }
          .foregroundStyle(SerenityPalette.textSecondary)
          .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .hoverCursor(.pointingHand)
      }
    }
    .padding(showQuickAddForm ? 16 : 12)
    .frame(maxWidth: .infinity, alignment: .leading)
    .background(SerenityPalette.panelBackground, in: RoundedRectangle(cornerRadius: 16, style: .continuous))
    .overlay(
      RoundedRectangle(cornerRadius: 16, style: .continuous)
        .stroke(SerenityPalette.border, lineWidth: 1)
    )
  }

  private var quickProjectCreator: some View {
    VStack(alignment: .leading, spacing: 10) {
      HStack {
        Label(assignableProjects.isEmpty ? "Create a project to organize this task" : "New project", systemImage: "folder.badge.plus")
          .font(SerenityType.bodyMedium)
          .foregroundStyle(SerenityPalette.textPrimary)
      }

      TextField("Project name", text: $quickProjectName)
        .textFieldStyle(.plain)
        .serenityInputField()

      TextField("Description (optional)", text: $quickProjectDescription)
        .textFieldStyle(.plain)
        .serenityInputField()

      HStack(spacing: 10) {
        ColorPicker("Project color", selection: $quickProjectColor, supportsOpacity: false)
          .labelsHidden()
        Text(ProjectColorCodec.hex(from: quickProjectColor))
          .font(SerenityType.scaledSystem(size: 11, weight: .regular, design: .monospaced))
          .foregroundStyle(SerenityPalette.textSecondary)

        Spacer()

        Button("Cancel") {
          resetQuickProjectForm()
          showQuickProjectCreator = false
        }
        .buttonStyle(SerenitySecondaryButtonStyle())
        .hoverCursor(.pointingHand)

        Button("Create Project") {
          let name = quickProjectName
          let description = quickProjectDescription
          let colorHex = ProjectColorCodec.hex(from: quickProjectColor)

          Task {
            guard let project = await appState.createProject(
              name: name,
              description: description,
              color: colorHex
            ) else {
              return
            }

            newTaskProjectID = project.id
            resetQuickProjectForm()
            showQuickProjectCreator = false
          }
        }
        .buttonStyle(SerenityPrimaryButtonStyle())
        .hoverCursor(.pointingHand)
        .disabled(quickProjectName.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
      }
    }
    .padding(12)
    .background(SerenityPalette.innerCardBackground, in: RoundedRectangle(cornerRadius: 12, style: .continuous))
    .overlay(
      RoundedRectangle(cornerRadius: 12, style: .continuous)
        .stroke(SerenityPalette.thinBorder, lineWidth: 1)
    )
  }

  @ViewBuilder
  private func taskRow(_ task: TaskEntity) -> some View {
    let isExpanded = expandedTaskID == task.id
    let projectName = projectName(for: task.projectId)
    let completedSubtasks = task.subtasks.filter(\.completed).count
    let commentCount = task.activity.filter { $0.kind == .comment }.count
    let hasSummary = task.dueDate != nil || projectName != nil || !task.subtasks.isEmpty || commentCount > 0

    VStack(alignment: .leading, spacing: 10) {
      HStack(spacing: 12) {
        // Shown only once a selection exists (started with Cmd-click). Rendering
        // it always put an unchecked circle next to a checked completion box on
        // every finished row, which read as done and not-done at once.
        if isSelecting {
          Button {
            appState.toggleTaskSelection(id: task.id)
          } label: {
            Image(systemName: appState.selectedTaskIDs.contains(task.id) ? "checkmark.square.fill" : "square")
              .foregroundStyle(appState.selectedTaskIDs.contains(task.id) ? SerenityPalette.accent : SerenityPalette.textSecondary)
          }
          .buttonStyle(.plain)
          .hoverCursor(.pointingHand)
          .accessibilityLabel(appState.selectedTaskIDs.contains(task.id) ? "Deselect \(task.title)" : "Select \(task.title)")
        }

        Button {
          Task { await appState.toggleTaskCompletion(id: task.id) }
        } label: {
          SerenityCheckbox(isOn: task.completed)
        }
        .buttonStyle(.plain)
          .hoverCursor(.pointingHand)
          .accessibilityLabel(task.completed ? "Mark \(task.title) incomplete" : "Mark \(task.title) complete")

        taskEditorButton(task, accessibilityLabel: "Edit task \(task.title)") {
          Text(task.title)
            .font(SerenityType.scaledSystem(size: 16, weight: .medium))
            .foregroundStyle(task.completed ? SerenityPalette.textSecondary : SerenityPalette.textPrimary)
            .strikethrough(task.completed)
            .lineLimit(1)
        }

        Text(task.priority.rawValue.capitalized)
          .font(SerenityType.caption)
          .padding(.horizontal, 9)
          .padding(.vertical, 3)
          .background(priorityColor(task.priority).opacity(0.18), in: Capsule())

        FocusOnTaskButton(task: task)

        Button {
          withAnimation(.easeInOut(duration: 0.18)) {
            expandedTaskID = isExpanded ? nil : task.id
          }
        } label: {
          Image(systemName: "chevron.right")
            .font(SerenityType.scaledSystem(size: 11, weight: .semibold))
            .foregroundStyle(SerenityPalette.textSecondary)
            .rotationEffect(.degrees(isExpanded ? 90 : 0))
            .frame(width: 22, height: 22)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .hoverCursor(.pointingHand)
        .accessibilityLabel(isExpanded ? "Collapse task details" : "Expand task details")
        .accessibilityValue(task.title)
      }

      if hasSummary {
        taskEditorButton(task, accessibilityLabel: "Edit task \(task.title) details") {
          HStack(spacing: 14) {
            if let dueDate = task.dueDate {
              Label(SerenityDateText.dueWithTime(dueDate), systemImage: "calendar")
                .foregroundStyle(isOverdue(task) ? Color.red : SerenityPalette.textSecondary)
            }
            if let projectName {
              Label(projectName, systemImage: "folder")
            }
            if !task.subtasks.isEmpty {
              Label("\(completedSubtasks)/\(task.subtasks.count) subtasks", systemImage: "checklist")
            }
            if commentCount > 0 {
              Label("\(commentCount) comment\(commentCount == 1 ? "" : "s")", systemImage: "bubble.left")
            }
          }
          .font(SerenityType.caption)
          .foregroundStyle(SerenityPalette.textSecondary)
          .lineLimit(1)
        }
      }

      if isExpanded {
        TaskDetailPanel(task: task, onEditTask: onEditTask)
      }
    }
    .padding(.horizontal, 18)
    .padding(.vertical, 18)
    .background(
      appState.selectedTaskIDs.contains(task.id)
        ? SerenityPalette.accent.opacity(0.10)
        : (isOverdue(task) ? Color.red.opacity(0.06) : Color.clear)
    )
    .contentShape(Rectangle())
    // Starts a selection without giving every row a permanent selection
    // control. `TapGesture.modifiers` is macOS-only, so touch gets the
    // idiomatic long-press instead.
#if os(macOS)
    .simultaneousGesture(
      TapGesture()
        .modifiers(.command)
        .onEnded { _ in
          appState.toggleTaskSelection(id: task.id)
        }
    )
#else
    .simultaneousGesture(
      LongPressGesture(minimumDuration: 0.4)
        .onEnded { _ in
          appState.toggleTaskSelection(id: task.id)
        }
    )
#endif
  }

  private func taskEditorButton<Content: View>(
    _ task: TaskEntity,
    accessibilityLabel: String,
    @ViewBuilder content: () -> Content
  ) -> some View {
    Button {
      onEditTask(task)
    } label: {
      content()
        .frame(maxWidth: .infinity, alignment: .leading)
        .contentShape(Rectangle())
    }
    .buttonStyle(.plain)
    .hoverCursor(.pointingHand)
    .accessibilityLabel(accessibilityLabel)
    .accessibilityAddTraits(.isButton)
  }

  private var projectsView: some View {
    VStack(alignment: .leading, spacing: 16) {
      projectAddPanel

      GroupBox {
        VStack(alignment: .leading, spacing: 10) {
          if appState.projects.isEmpty {
            Text("No projects yet. Add one above to group your tasks.")
              .foregroundStyle(SerenityPalette.textSecondary)
          } else {
            ForEach(appState.projects) { project in
              projectRow(project)
            }
          }
        }
        .padding(.top, 4)
      } label: {
        HStack {
          Text("Projects")
          Spacer()
          Toggle("Include archived", isOn: $appState.includeArchivedProjects)
            .serenitySwitch()
            .font(SerenityType.caption)
            .onChange(of: appState.includeArchivedProjects) { _, _ in
              Task {
                await appState.refreshCoreWorkflowData()
              }
            }
        }
      }
    }
    .sheet(item: $editingProject) { project in
      ProjectEditorView(project: project) { name, description, color in
        Task {
          await appState.updateProject(id: project.id, name: name, description: description, color: color)
        }
      }
      .serenityDesktopSheetSize(minWidth: 420, minHeight: 260)
    }
    .confirmationDialog(
      "Delete \(projectPendingDeletion?.name ?? "this project")?",
      isPresented: Binding(
        get: { projectPendingDeletion != nil },
        set: { if !$0 { projectPendingDeletion = nil } }
      ),
      titleVisibility: .visible
    ) {
      Button("Delete Project", role: .destructive) {
        guard let project = projectPendingDeletion else { return }
        projectPendingDeletion = nil
        Task {
          await appState.deleteProject(id: project.id)
        }
      }
      Button("Cancel", role: .cancel) {
        projectPendingDeletion = nil
      }
    } message: {
      Text("Tasks assigned to it stay, but lose their project.")
    }
  }

  private func projectRow(_ project: ProjectEntity) -> some View {
    let taskCount = appState.tasks.filter { $0.projectId == project.id }.count

    return VStack(alignment: .leading, spacing: 8) {
      HStack(spacing: 10) {
        Circle()
          .fill(ProjectColorCodec.color(from: project.color) ?? SerenityPalette.accent)
          .frame(width: 10, height: 10)

        VStack(alignment: .leading, spacing: 2) {
          Text(project.name)
            .font(SerenityType.bodyLarge.weight(.semibold))
          if let description = project.description, !description.isEmpty {
            Text(description)
              .font(SerenityType.caption)
              .foregroundStyle(SerenityPalette.textSecondary)
          }
        }

        Spacer()

        Text("\(taskCount) task\(taskCount == 1 ? "" : "s")")
          .font(SerenityType.caption)
          .foregroundStyle(SerenityPalette.textSecondary)

        Text(project.archived ? "Archived" : "Active")
          .font(SerenityType.caption)
          .foregroundStyle(project.archived ? SerenityPalette.textSecondary : .green)
      }

      HStack(spacing: 8) {
        Button("Edit") {
          editingProject = project
        }
        .buttonStyle(SerenitySecondaryButtonStyle())
        .hoverCursor(.pointingHand)

        Button(project.archived ? "Unarchive" : "Archive") {
          Task {
            await appState.toggleProjectArchive(id: project.id)
          }
        }
        .buttonStyle(SerenitySecondaryButtonStyle())
        .hoverCursor(.pointingHand)

        Spacer()

        Button("Delete", role: .destructive) {
          projectPendingDeletion = project
        }
        .buttonStyle(SerenitySecondaryButtonStyle())
        .hoverCursor(.pointingHand)
      }
    }
    .padding(10)
    .background(SerenityPalette.innerCardBackground, in: RoundedRectangle(cornerRadius: 10, style: .continuous))
  }

  private var projectAddPanel: some View {
    VStack(alignment: .leading, spacing: 10) {
      if showProjectCreator {
        TextField("Project name", text: $newProjectName)
          .textFieldStyle(.plain)
          .serenityInputField()

        TextField("Description (optional)", text: $newProjectDescription)
          .textFieldStyle(.plain)
          .serenityInputField()

        HStack(spacing: 10) {
          ColorPicker("Project color", selection: $newProjectColor, supportsOpacity: false)
            .labelsHidden()
          Text(ProjectColorCodec.hex(from: newProjectColor))
            .font(SerenityType.scaledSystem(size: 11, weight: .regular, design: .monospaced))
            .foregroundStyle(SerenityPalette.textSecondary)

          Spacer(minLength: 0)
        }

        HStack(spacing: 12) {
          Button("Create Project") {
            let name = newProjectName
            let description = newProjectDescription
            let colorHex = ProjectColorCodec.hex(from: newProjectColor)

            Task {
              guard await appState.createProject(
                name: name,
                description: description,
                color: colorHex
              ) != nil else { return }

              resetProjectForm()
              showProjectCreator = false
            }
          }
          .buttonStyle(SerenityPrimaryButtonStyle())
          .hoverCursor(.pointingHand)
          .disabled(newProjectName.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)

          Button("Cancel") {
            resetProjectForm()
            showProjectCreator = false
          }
          .buttonStyle(SerenitySecondaryButtonStyle())
          .hoverCursor(.pointingHand)
        }
      } else {
        Button {
          showProjectCreator = true
        } label: {
          HStack(spacing: 10) {
            Image(systemName: "plus")
              .font(SerenityType.scaledSystem(size: 13, weight: .semibold))
            Text("Add a project")
              .font(SerenityType.bodyMedium)
            Spacer()
          }
          .foregroundStyle(SerenityPalette.textSecondary)
          .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .hoverCursor(.pointingHand)
      }
    }
    .padding(showProjectCreator ? 16 : 12)
    .frame(maxWidth: .infinity, alignment: .leading)
    .background(SerenityPalette.panelBackground, in: RoundedRectangle(cornerRadius: 16, style: .continuous))
    .overlay(
      RoundedRectangle(cornerRadius: 16, style: .continuous)
        .stroke(SerenityPalette.border, lineWidth: 1)
    )
  }

  private var calendarView: some View {
    VStack(alignment: .leading, spacing: 14) {
      HStack(alignment: .top, spacing: 12) {
        VStack(alignment: .leading, spacing: 4) {
          Text("Schedule Calendar")
            .font(SerenityType.sectionTitle)
          Text("\(dueTasksSorted.count) task\(dueTasksSorted.count == 1 ? "" : "s") with due dates")
            .font(SerenityType.body)
            .foregroundStyle(SerenityPalette.textSecondary)
        }

        Spacer(minLength: 16)

        serenityChip("Today \(appState.todayTasks.count)", tint: SerenityPalette.accent)
        serenityChip("Overdue \(appState.overdueTasks.count)", tint: appState.overdueTasks.isEmpty ? SerenityPalette.textSecondary : .red)

        HStack(spacing: 6) {
          Button {
            shiftCalendarMonth(by: -1)
          } label: {
            Image(systemName: "chevron.left")
              .font(SerenityType.scaledSystem(size: 11, weight: .semibold))
              .frame(width: 26, height: 26)
          }
          .buttonStyle(SerenitySecondaryButtonStyle())
            .hoverCursor(.pointingHand)

          Text(calendarVisibleMonth.formatted(.dateTime.month(.wide).year()))
            .font(SerenityType.bodyMedium)
            .frame(minWidth: 170, alignment: .center)

          Button {
            shiftCalendarMonth(by: 1)
          } label: {
            Image(systemName: "chevron.right")
              .font(SerenityType.scaledSystem(size: 11, weight: .semibold))
              .frame(width: 26, height: 26)
          }
          .buttonStyle(SerenitySecondaryButtonStyle())
            .hoverCursor(.pointingHand)
        }

        Button("Today") {
          jumpCalendarToToday()
        }
        .buttonStyle(SerenitySecondaryButtonStyle())
          .hoverCursor(.pointingHand)
      }

      ViewThatFits(in: .horizontal) {
        HStack(alignment: .top, spacing: 14) {
          calendarMonthPanel
          calendarAgendaPanel
            .frame(width: 340)
        }

        VStack(alignment: .leading, spacing: 14) {
          calendarMonthPanel
          calendarAgendaPanel
        }
      }
    }
  }

  private var displayedTasks: [TaskEntity] {
    let query = searchQuery.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()

    return appState.tasks
      .filter { task in
        guard taskFilter.includes(task) else { return false }
        guard !query.isEmpty else { return true }
        let haystack = [
          task.title,
          task.description ?? "",
          TaskLength.shownTags(task.tags).joined(separator: " "),
          task.subtasks.map(\.title).joined(separator: " "),
        ]
          .joined(separator: " ")
          .lowercased()
        return haystack.contains(query)
      }
      .sorted { lhs, rhs in
        (lhs.dueDate ?? lhs.createdAt) < (rhs.dueDate ?? rhs.createdAt)
      }
  }

  /// Grouped in bucket order, each group keeping the due-date sort above.
  private var groupedTasks: [(bucket: DueBucket, tasks: [TaskEntity])] {
    let grouped = Dictionary(grouping: displayedTasks) { DueBucket.containing($0) }
    return DueBucket.allCases.compactMap { bucket in
      guard let tasks = grouped[bucket], !tasks.isEmpty else { return nil }
      return (bucket, tasks)
    }
  }

  private var dueTasksSorted: [TaskEntity] {
    appState.tasks
      .filter { $0.dueDate != nil }
      .sorted { lhs, rhs in
        (lhs.dueDate ?? lhs.createdAt) < (rhs.dueDate ?? rhs.createdAt)
      }
  }

  private var dueTasksByDay: [Date: [TaskEntity]] {
    Dictionary(grouping: dueTasksSorted) { task in
      Calendar.current.startOfDay(for: task.dueDate ?? task.createdAt)
    }
  }

  private var selectedDayStart: Date {
    Calendar.current.startOfDay(for: selectedCalendarDate)
  }

  private var selectedDayTasks: [TaskEntity] {
    (dueTasksByDay[selectedDayStart] ?? [])
      .sorted { lhs, rhs in
        (lhs.dueDate ?? lhs.createdAt) < (rhs.dueDate ?? rhs.createdAt)
      }
  }

  private var calendarWeekdaySymbols: [String] {
    Calendar.current.orderedVeryShortStandaloneWeekdaySymbols()
  }

  private var calendarGridDates: [Date] {
    Calendar.current.monthGridDates(for: calendarVisibleMonth)
  }

  private var calendarMonthPanel: some View {
    VStack(alignment: .leading, spacing: 8) {
      HStack(spacing: 8) {
        ForEach(Array(calendarWeekdaySymbols.enumerated()), id: \.offset) { _, symbol in
          Text(symbol)
            .font(SerenityType.caption)
            .foregroundStyle(SerenityPalette.textSecondary)
            .frame(maxWidth: .infinity)
        }
      }
      .padding(.horizontal, 4)

      LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: 6), count: 7), spacing: 6) {
        ForEach(calendarGridDates, id: \.self) { date in
          calendarDayCell(date)
        }
      }
    }
    .padding(14)
    .frame(maxWidth: .infinity, alignment: .leading)
    .background(SerenityPalette.panelBackground, in: RoundedRectangle(cornerRadius: 16, style: .continuous))
    .overlay(
      RoundedRectangle(cornerRadius: 16, style: .continuous)
        .stroke(SerenityPalette.border, lineWidth: 1)
    )
  }

  private var calendarAgendaPanel: some View {
    VStack(alignment: .leading, spacing: 12) {
      HStack(alignment: .firstTextBaseline) {
        Text(selectedDayStart.formatted(date: .complete, time: .omitted))
          .font(SerenityType.sectionTitle)
          .lineLimit(1)
        Spacer(minLength: 8)
        serenityChip("\(selectedDayTasks.count) due", tint: SerenityPalette.accent)
      }

      HStack(spacing: 8) {
        serenityChip("\(selectedDayTasks.filter { !$0.completed }.count) open", tint: .orange)
        serenityChip("\(selectedDayTasks.filter(\.completed).count) done", tint: .green)
      }

      if selectedDayTasks.isEmpty {
        Text("No tasks due on this date.")
          .font(SerenityType.body)
          .foregroundStyle(SerenityPalette.textSecondary)
          .padding(.top, 2)
      } else {
        VStack(spacing: 8) {
          ForEach(Array(selectedDayTasks.prefix(8))) { task in
            calendarAgendaTaskRow(task)
          }
        }

        if selectedDayTasks.count > 8 {
          Text("+\(selectedDayTasks.count - 8) more due task\(selectedDayTasks.count - 8 == 1 ? "" : "s")")
            .font(SerenityType.caption)
            .foregroundStyle(SerenityPalette.textSecondary)
            .padding(.top, 2)
        }
      }
    }
    .padding(14)
    .frame(maxWidth: .infinity, alignment: .leading)
    .background(SerenityPalette.panelBackground, in: RoundedRectangle(cornerRadius: 16, style: .continuous))
    .overlay(
      RoundedRectangle(cornerRadius: 16, style: .continuous)
        .stroke(SerenityPalette.border, lineWidth: 1)
    )
  }

  private func calendarDayCell(_ date: Date) -> some View {
    let calendar = Calendar.current
    let dayStart = calendar.startOfDay(for: date)
    let isSelected = calendar.isDate(dayStart, inSameDayAs: selectedDayStart)
    let isInVisibleMonth = calendar.isDate(dayStart, equalTo: calendarVisibleMonth, toGranularity: .month)
    let isToday = calendar.isDateInToday(dayStart)
    let dueItems = dueTasksByDay[dayStart] ?? []
    let openDueCount = dueItems.filter { !$0.completed }.count

    return Button {
      selectedCalendarDate = dayStart
      calendarVisibleMonth = calendar.startOfMonth(for: dayStart)
    } label: {
      VStack(alignment: .leading, spacing: 5) {
        HStack(spacing: 6) {
          Text("\(calendar.component(.day, from: dayStart))")
            .font(SerenityType.bodyMedium.weight(isSelected ? .semibold : .regular))
            .foregroundStyle(isSelected ? SerenityPalette.textOnInteractiveSurface : SerenityPalette.textPrimary)

          Spacer(minLength: 0)

          if isToday {
            Circle()
              .fill(isSelected ? SerenityPalette.textOnInteractiveSurface : SerenityPalette.accent)
              .frame(width: 6, height: 6)
          }
        }

        Spacer(minLength: 0)

        if !dueItems.isEmpty {
          HStack(spacing: 4) {
            Circle()
              .fill(openDueCount == 0 ? .green : SerenityPalette.accent)
              .frame(width: 6, height: 6)

            Text("\(dueItems.count)")
              .font(SerenityType.caption)
              .foregroundStyle(isSelected ? SerenityPalette.textOnInteractiveSurface.opacity(0.9) : SerenityPalette.textSecondary)
          }
        }
      }
      .padding(8)
      .frame(maxWidth: .infinity, minHeight: 62, alignment: .topLeading)
      .background(
        (isSelected ? SerenityPalette.activeItemBackground : SerenityPalette.innerCardBackground.opacity(isInVisibleMonth ? 0.58 : 0.3)),
        in: RoundedRectangle(cornerRadius: 10, style: .continuous)
      )
      .overlay(
        RoundedRectangle(cornerRadius: 10, style: .continuous)
          .stroke(isSelected ? SerenityPalette.border : SerenityPalette.thinBorder, lineWidth: 1)
      )
      .opacity(isInVisibleMonth ? 1 : 0.44)
    }
    .buttonStyle(.plain)
    .hoverCursor(.pointingHand)
  }

  private func calendarAgendaTaskRow(_ task: TaskEntity) -> some View {
    HStack(alignment: .top, spacing: 8) {
      Circle()
        .fill(task.completed ? .green : priorityColor(task.priority))
        .frame(width: 8, height: 8)
        .padding(.top, 4)

      VStack(alignment: .leading, spacing: 2) {
        Text(task.title)
          .font(SerenityType.bodyMedium)
          .strikethrough(task.completed)
          .lineLimit(2)

        HStack(spacing: 6) {
          if let dueDate = task.dueDate {
            Text(dueDate.formatted(date: .omitted, time: .shortened))
          }
          if let projectName = projectName(for: task.projectId) {
            Text(projectName)
          }
        }
        .font(SerenityType.caption)
        .foregroundStyle(SerenityPalette.textSecondary)
      }

      Spacer(minLength: 0)
    }
    .padding(.horizontal, 10)
    .padding(.vertical, 8)
    .background(SerenityPalette.innerCardBackground, in: RoundedRectangle(cornerRadius: 10, style: .continuous))
    .overlay(
      RoundedRectangle(cornerRadius: 10, style: .continuous)
        .stroke(SerenityPalette.thinBorder, lineWidth: 1)
    )
  }

  private func jumpCalendarToToday() {
    let today = Calendar.current.startOfDay(for: Date())
    selectedCalendarDate = today
    calendarVisibleMonth = Calendar.current.startOfMonth(for: today)
  }

  private func shiftCalendarMonth(by value: Int) {
    let calendar = Calendar.current
    guard let shifted = calendar.date(byAdding: .month, value: value, to: calendarVisibleMonth) else { return }
    let monthStart = calendar.startOfMonth(for: shifted)
    let preferredDay = calendar.component(.day, from: selectedCalendarDate)
    let dayCount = calendar.range(of: .day, in: .month, for: monthStart)?.count ?? 30
    let clampedDay = min(preferredDay, dayCount)
    let nextSelected = calendar.date(byAdding: .day, value: clampedDay - 1, to: monthStart) ?? monthStart
    calendarVisibleMonth = monthStart
    selectedCalendarDate = calendar.startOfDay(for: nextSelected)
  }

  private func isOverdue(_ task: TaskEntity) -> Bool {
    guard let dueDate = task.dueDate else { return false }
    return !task.completed && dueDate < Calendar.current.startOfDay(for: Date())
  }

  private func priorityColor(_ priority: TaskPriority) -> Color {
    switch priority {
    case .low:
      return .mint
    case .medium:
      return .orange
    case .high:
      return .red
    }
  }

  private func priorityIcon(_ priority: TaskPriority) -> String {
    switch priority {
    case .low:
      return "arrow.down.circle"
    case .medium:
      return "equal.circle"
    case .high:
      return "exclamationmark.circle"
    }
  }

  private var assignableProjects: [ProjectEntity] {
    appState.projects.filter { !$0.archived }
  }

  private var projectDropdownOptions: [SerenityDropdownOption<String>] {
    [SerenityDropdownOption(value: "", title: "No project", systemImage: "minus.circle")] +
      assignableProjects.map { project in
        SerenityDropdownOption(
          value: project.id,
          title: project.name,
          subtitle: project.description,
          tint: ProjectColorCodec.color(from: project.color) ?? SerenityPalette.accent
        )
      }
  }

  private var priorityDropdownOptions: [SerenityDropdownOption<TaskPriority>] {
    TaskPriority.allCases.map { priority in
      SerenityDropdownOption(
        value: priority,
        title: priority.rawValue.capitalized,
        systemImage: priorityIcon(priority),
        tint: priorityColor(priority)
      )
    }
  }

  private func projectName(for projectID: String?) -> String? {
    guard let projectID else { return nil }
    return appState.projects.first(where: { $0.id == projectID })?.name
  }

  private func resetQuickProjectForm() {
    quickProjectName = ""
    quickProjectDescription = ""
    quickProjectColor = ProjectColorCodec.fallbackColor
  }

  private func resetProjectForm() {
    newProjectName = ""
    newProjectDescription = ""
    newProjectColor = ProjectColorCodec.fallbackColor
  }

}

/// Home's daily surface. Three bands — what slipped, what is due, what has not
/// been scheduled — so nothing captured can fall out of view. Empty bands are
/// omitted entirely rather than reporting zero.
private struct TodayOverviewView: View {
  let onEditTask: (TaskEntity) -> Void

  @EnvironmentObject private var appState: AppState

  @State private var expandedTaskID: String?

  private var bands: [(kind: DaySheet.Band, tasks: [TaskEntity])] {
    [
      (.overdue, appState.overdueTasks),
      (.today, appState.todayTasks),
      (.upcoming, appState.upcomingTasks),
      (.inbox, appState.inboxTasks),
    ]
    .filter { !$0.tasks.isEmpty }
  }

  var body: some View {
    VStack(alignment: .leading, spacing: 18) {
      if bands.isEmpty {
        SerenityEmptyState(
          icon: "checkmark.circle",
          title: "Nothing waiting",
          message: "Capture something above, or open ActionHub to plan ahead."
        ) {
          Button("Open ActionHub") {
            appState.setSection(.actionHub)
          }
          .buttonStyle(SerenitySecondaryButtonStyle())
          .hoverCursor(.pointingHand)
        }
      } else {
        ForEach(bands, id: \.kind) { band in
          bandSection(band.kind, tasks: band.tasks)
        }
      }
    }
  }

  private func bandSection(_ kind: DaySheet.Band, tasks: [TaskEntity]) -> some View {
    VStack(alignment: .leading, spacing: 1) {
      HStack(alignment: .firstTextBaseline, spacing: 10) {
        Text(title(of: kind))
          .font(.system(size: 14, weight: .semibold))
        Text(DaySheet.summary(of: tasks, in: kind))
          .font(.system(size: 12))
          .foregroundStyle(SerenityPalette.textSecondary)
        Spacer(minLength: 8)
        if kind == .overdue {
          Button(tasks.count == 1 ? "Move to today" : tasks.count == 2 ? "Move both to today" : "Move all to today") {
            moveToToday(tasks)
          }
          .buttonStyle(.plain)
          .font(.system(size: 12, weight: .medium))
          .foregroundStyle(SerenityPalette.textSecondary)
          .hoverCursor(.pointingHand)
        }
      }
      .padding(.horizontal, 8)
      .padding(.bottom, 6)

      if kind == .today {
        TimelineView(.periodic(from: .now, by: 60)) { context in
          todayRows(tasks, now: context.date)
        }
      } else {
        ForEach(tasks) { task in
          row(task, in: kind)
        }
      }
    }
    .padding(.leading, 16)
    .frame(maxWidth: .infinity, alignment: .leading)
    .overlay(alignment: .leading) {
      Rectangle()
        .fill(kind == .overdue ? SerenityPalette.overdue : SerenityPalette.textSecondary.opacity(0.3))
        .frame(width: 2)
    }
  }

  private func todayRows(_ tasks: [TaskEntity], now: Date) -> some View {
    let split = DaySheet.splitToday(tasks, now: now)
    return VStack(alignment: .leading, spacing: 1) {
      ForEach(split.past) { row($0, in: .today) }
      if !split.past.isEmpty || !split.ahead.isEmpty {
        nowLine(now)
      }
      ForEach(split.ahead) { row($0, in: .today) }
      ForEach(split.untimed) { row($0, in: .today) }
    }
  }

  private func nowLine(_ now: Date) -> some View {
    HStack(spacing: 8) {
      Text("Now \(now.formatted(date: .omitted, time: .shortened))")
        .font(.system(size: 11))
        .monospacedDigit()
        .foregroundStyle(SerenityPalette.accent)
        .fixedSize()
      Rectangle()
        .fill(SerenityPalette.accent.opacity(0.45))
        .frame(height: 1)
        .accessibilityHidden(true)
    }
    .padding(.horizontal, 8)
    .frame(height: 18)
  }

  private func row(_ task: TaskEntity, in kind: DaySheet.Band) -> some View {
    TaskLineRow(
      task: task,
      project: appState.projects.first { $0.id == task.projectId },
      gutter: DaySheet.gutter(for: task, in: kind),
      gutterColor: gutterColor(task, in: kind),
      isExpanded: expandedTaskID == task.id,
      onToggleExpanded: { toggleExpansion(of: task) },
      onEditTask: onEditTask
    )
  }

  private func title(of kind: DaySheet.Band) -> String {
    switch kind {
    case .overdue: return "Overdue"
    case .today: return "Today"
    case .upcoming: return "Next 7 days"
    case .inbox: return "Inbox"
    }
  }

  private func gutterColor(_ task: TaskEntity, in kind: DaySheet.Band) -> Color {
    switch kind {
    case .overdue: return SerenityPalette.overdue
    case .today where !DaySheet.isTimed(task): return SerenityPalette.textSecondary.opacity(0.7)
    default: return SerenityPalette.textSecondary
    }
  }

  private func moveToToday(_ tasks: [TaskEntity]) {
    let previous = tasks.map { ($0.id, $0.dueDate) }
    Task {
      for task in tasks { await appState.scheduleTask(id: task.id, on: Date()) }
      appState.offerUndo(tasks.count == 1 ? "Moved 1 task to today" : "Moved \(tasks.count) tasks to today") { [weak appState] in
        for (id, due) in previous {
          await appState?.adjustTask(id: id) { $0.dueDate = due }
        }
      }
    }
  }

  private func toggleExpansion(of task: TaskEntity) {
    withAnimation(.easeInOut(duration: 0.18)) {
      expandedTaskID = expandedTaskID == task.id ? nil : task.id
    }
  }
}

/// One task on one line: when, checkbox, title, then project and priority in fixed columns
/// so they line up down a list. The details open underneath. Type sizes are fixed, outside the
/// small-laptop scale, which made one-line rows too small to read.
private struct TaskLineRow: View {
  let task: TaskEntity
  let project: ProjectEntity?
  let gutter: String
  let gutterColor: Color
  let isExpanded: Bool
  let onToggleExpanded: () -> Void
  let onEditTask: (TaskEntity) -> Void

  @EnvironmentObject private var appState: AppState
  @State private var hovering = false

  private static let gutterWidth: CGFloat = 66

  var body: some View {
    VStack(alignment: .leading, spacing: 0) {
      line
      if isExpanded {
        TaskDetailPanel(task: task, onEditTask: onEditTask)
          .padding(.leading, 8 + Self.gutterWidth + 10)
          .padding(.trailing, 8)
          .padding(.top, 6)
          .padding(.bottom, 14)
      }
    }
  }

  private var line: some View {
    HStack(spacing: 10) {
      Text(gutter)
        .font(.system(size: 12))
        .monospacedDigit()
        .foregroundStyle(gutterColor)
        .lineLimit(1)
        .frame(width: Self.gutterWidth, alignment: .leading)
        .help(task.dueDate.map { SerenityDateText.dueWithTime($0) } ?? "")

      Button {
        Task { await appState.toggleTaskCompletion(id: task.id) }
      } label: {
        SerenityCheckbox(isOn: task.completed)
      }
      .buttonStyle(.plain)
      .hoverCursor(.pointingHand)
      .accessibilityLabel(task.completed ? "Mark \(task.title) incomplete" : "Mark \(task.title) complete")

      Text(task.title)
        .font(.system(size: 14))
        .strikethrough(task.completed, color: SerenityPalette.textSecondary)
        .foregroundStyle(task.completed ? SerenityPalette.textSecondary : SerenityPalette.textPrimary)
        .lineLimit(1)
        // The buttons on the right only exist under a pointer, so VoiceOver opens the row here.
        .accessibilityAddTraits(.isButton)
        .accessibilityValue(isExpanded ? "Expanded" : "Collapsed")
        .accessibilityAction { onToggleExpanded() }

      if !task.subtasks.isEmpty { subtaskProgress }

      Spacer(minLength: 8)

      actions
      projectColumn
      priorityColumn
    }
    .padding(.horizontal, 8)
    .frame(minHeight: 34)
    .background(hovering ? SerenityPalette.innerCardBackground : Color.clear, in: RoundedRectangle(cornerRadius: 8, style: .continuous))
    // The whole row opens the task, not just the chevron.
    .contentShape(Rectangle())
    .hoverCursor(.pointingHand)
    .onHover { hovering = $0 }
    .onTapGesture(perform: onToggleExpanded)
  }

  private var subtaskProgress: some View {
    let done = task.subtasks.filter(\.completed).count
    return HStack(spacing: 6) {
      ZStack {
        Circle().fill(SerenityPalette.textSecondary.opacity(0.25))
        // A stroke as wide as the radius fills the slice like a pie.
        Circle()
          .trim(from: 0, to: CGFloat(done) / CGFloat(task.subtasks.count))
          .stroke(SerenityPalette.textSecondary, lineWidth: 5.5)
          .rotationEffect(.degrees(-90))
          .frame(width: 5.5, height: 5.5)
      }
      .frame(width: 11, height: 11)
      .accessibilityHidden(true)
      Text("\(done) of \(task.subtasks.count)")
        .font(.system(size: 12))
        .foregroundStyle(SerenityPalette.textSecondary)
    }
    .fixedSize()
    .accessibilityElement(children: .ignore)
    .accessibilityLabel("\(done) of \(task.subtasks.count) subtasks done")
  }

  private var actions: some View {
    HStack(spacing: 2) {
      FocusOnTaskButton(task: task)
        .opacity(hovering || appState.isFocusing(onTask: task.id) ? 1 : 0)
      if !task.completed {
        SnoozeMenu(subject: task.title, iconOnly: true) { day in
          Task { await appState.snoozeTask(id: task.id, until: day) }
        }
        .opacity(hovering ? 1 : 0)
      }
      Button(action: onToggleExpanded) {
        Image(systemName: "chevron.right")
          .font(SerenityType.scaledSystem(size: 11, weight: .semibold))
          .foregroundStyle(SerenityPalette.textSecondary)
          .rotationEffect(.degrees(isExpanded ? 90 : 0))
          .frame(width: 22, height: 22)
          .contentShape(Rectangle())
      }
      .buttonStyle(.plain)
      .hoverCursor(.pointingHand)
      .accessibilityLabel(isExpanded ? "Collapse task details" : "Expand task details")
      .accessibilityValue(task.title)
      .opacity(hovering || isExpanded ? 1 : 0)
    }
  }

  private var projectColumn: some View {
    HStack(spacing: 6) {
      if let project {
        Circle()
          .fill(ProjectColorCodec.color(from: project.color) ?? SerenityPalette.accent)
          .frame(width: 6, height: 6)
        Text(project.name)
          .font(.system(size: 12))
          .foregroundStyle(SerenityPalette.textSecondary)
          .lineLimit(1)
      }
    }
    .frame(width: 88, alignment: .leading)
  }

  /// Medium is the default, so it says nothing.
  private var priorityColumn: some View {
    HStack(alignment: .bottom, spacing: 1.5) {
      if task.priority != .medium {
        ForEach(0..<3, id: \.self) { bar in
          RoundedRectangle(cornerRadius: 1)
            .fill(task.priority == .high || bar == 0 ? SerenityPalette.textPrimary : SerenityPalette.textSecondary.opacity(0.4))
            .frame(width: 3, height: CGFloat(5 + bar * 3))
        }
      }
    }
    .frame(width: 13, height: 11, alignment: .bottomLeading)
    .accessibilityElement()
    .accessibilityLabel("\(task.priority.rawValue.capitalized) priority")
    .accessibilityHidden(task.priority == .medium)
  }
}

private struct SerenityDateRangePicker: View {
  @Environment(\.serenityCompactLayout) private var compactLayout
  @Binding var isEnabled: Bool
  @Binding var startDate: Date
  @Binding var endDate: Date
  let title: String
  let showsEnableToggle: Bool
  let onApply: () -> Void
  let onClose: () -> Void

  @State private var visibleMonth: Date
  @State private var nextPick: NextPick = .start

  private enum NextPick { case start, end }

  init(
    isEnabled: Binding<Bool>,
    startDate: Binding<Date>,
    endDate: Binding<Date>,
    title: String = "Filter by date range",
    showsEnableToggle: Bool = true,
    onApply: @escaping () -> Void,
    onClose: @escaping () -> Void
  ) {
    _isEnabled = isEnabled
    _startDate = startDate
    _endDate = endDate
    self.title = title
    self.showsEnableToggle = showsEnableToggle
    self.onApply = onApply
    self.onClose = onClose
    let anchor = isEnabled.wrappedValue ? startDate.wrappedValue : Date()
    _visibleMonth = State(initialValue: Calendar.current.startOfMonth(for: anchor))
  }

  private let columns = Array(repeating: GridItem(.flexible(), spacing: 4), count: 7)

  private var weekdaySymbols: [String] {
    Calendar.current.orderedVeryShortStandaloneWeekdaySymbols()
  }

  private var gridDates: [Date] {
    Calendar.current.monthGridDates(for: visibleMonth)
  }

  var body: some View {
    VStack(alignment: .leading, spacing: 14) {
      if showsEnableToggle {
        Toggle(isOn: $isEnabled) {
          Text(title)
            .font(SerenityType.bodyMedium)
        }
        .serenitySwitch()
        .tint(SerenityPalette.accent)
        .onChange(of: isEnabled) { _, _ in onApply() }
      } else {
        Text(title)
          .font(SerenityType.bodyMedium.weight(.semibold))
      }

      if isEnabled || !showsEnableToggle {
        calendarBody
      }
    }
    .padding(16)
    .frame(width: 320)
  }

  private var calendarBody: some View {
    VStack(alignment: .leading, spacing: 12) {
      monthHeader
      weekdayRow
      grid
      Divider().overlay(SerenityPalette.thinBorder)
      rangeSummary
      footerButtons
    }
  }

  private var monthHeader: some View {
    HStack(spacing: 8) {
      Button { shiftMonth(by: -1) } label: {
        Image(systemName: "chevron.left")
          .font(SerenityType.scaledSystem(size: 11, weight: .semibold))
          .frame(width: 24, height: 24)
      }
      .buttonStyle(SerenitySecondaryButtonStyle())
      .hoverCursor(.pointingHand)

      Text(visibleMonth.formatted(.dateTime.month(.wide).year()))
        .font(SerenityType.bodyLarge.weight(.semibold))
        .frame(maxWidth: .infinity)

      Button { shiftMonth(by: 1) } label: {
        Image(systemName: "chevron.right")
          .font(SerenityType.scaledSystem(size: 11, weight: .semibold))
          .frame(width: 24, height: 24)
      }
      .buttonStyle(SerenitySecondaryButtonStyle())
      .hoverCursor(.pointingHand)
    }
  }

  private var weekdayRow: some View {
    HStack(spacing: 4) {
      ForEach(Array(weekdaySymbols.enumerated()), id: \.offset) { _, symbol in
        Text(symbol)
          .font(SerenityType.caption)
          .foregroundStyle(SerenityPalette.textSecondary)
          .frame(maxWidth: .infinity)
      }
    }
    .padding(.horizontal, 2)
  }

  private var grid: some View {
    LazyVGrid(columns: columns, spacing: 4) {
      ForEach(gridDates, id: \.self) { date in
        dayCell(date)
      }
    }
  }

  private func dayCell(_ date: Date) -> some View {
    let calendar = Calendar.current
    let day = calendar.startOfDay(for: date)
    let start = calendar.startOfDay(for: startDate)
    let end = calendar.startOfDay(for: endDate)
    let isStart = day == start
    let isEnd = day == end
    let isEndpoint = isStart || isEnd
    let isInRange = day > start && day < end
    let isToday = calendar.isDateInToday(day)
    let isInVisibleMonth = calendar.isDate(day, equalTo: visibleMonth, toGranularity: .month)

    return Button { handleTap(day) } label: {
      Text("\(calendar.component(.day, from: day))")
        .font(SerenityType.bodyMedium.weight(isEndpoint ? .semibold : .regular))
        .foregroundStyle(
          isEndpoint
            ? SerenityPalette.primaryActionForeground
            : SerenityPalette.textPrimary
        )
        .frame(maxWidth: .infinity, minHeight: compactLayout ? SerenityTouchMetrics.minimumTarget : 30)
        .background(
          dayBackground(isEndpoint: isEndpoint, isInRange: isInRange),
          in: RoundedRectangle(cornerRadius: 8, style: .continuous)
        )
        .overlay(
          RoundedRectangle(cornerRadius: 8, style: .continuous)
            .stroke(
              dayBorderColor(isEndpoint: isEndpoint, isInRange: isInRange, isToday: isToday),
              lineWidth: 1
            )
        )
        .opacity(isInVisibleMonth ? 1 : 0.32)
    }
    .buttonStyle(.plain)
    .hoverCursor(.pointingHand)
  }

  private func dayBackground(isEndpoint: Bool, isInRange: Bool) -> Color {
    if isEndpoint { return SerenityPalette.primaryActionBackground }
    if isInRange { return SerenityPalette.accent.opacity(0.18) }
    return Color.clear
  }

  private func dayBorderColor(isEndpoint: Bool, isInRange: Bool, isToday: Bool) -> Color {
    if isEndpoint { return SerenityPalette.primaryActionBackground }
    if isToday { return SerenityPalette.accent.opacity(0.6) }
    if isInRange { return SerenityPalette.accent.opacity(0.25) }
    return SerenityPalette.thinBorder
  }

  private var rangeSummary: some View {
    HStack(spacing: 12) {
      VStack(alignment: .leading, spacing: 2) {
        Text("FROM")
          .font(SerenityType.caption)
          .foregroundStyle(SerenityPalette.textSecondary)
        Text(startDate.formatted(.dateTime.month(.abbreviated).day().year()))
          .font(SerenityType.bodyMedium)
      }
      Spacer()
      Image(systemName: "arrow.right")
        .font(SerenityType.scaledSystem(size: 11, weight: .semibold))
        .foregroundStyle(SerenityPalette.textSecondary)
      Spacer()
      VStack(alignment: .trailing, spacing: 2) {
        Text("TO")
          .font(SerenityType.caption)
          .foregroundStyle(SerenityPalette.textSecondary)
        Text(endDate.formatted(.dateTime.month(.abbreviated).day().year()))
          .font(SerenityType.bodyMedium)
      }
    }
  }

  private var footerButtons: some View {
    HStack {
      Button("Today") {
        let today = Date()
        startDate = today
        endDate = today
        nextPick = .end
        visibleMonth = Calendar.current.startOfMonth(for: today)
      }
      .buttonStyle(SerenitySecondaryButtonStyle())
      .hoverCursor(.pointingHand)

      Spacer()

      Button("Apply") {
        onApply()
        onClose()
      }
      .buttonStyle(SerenityPrimaryButtonStyle())
      .hoverCursor(.pointingHand)
    }
  }

  private func handleTap(_ day: Date) {
    let calendar = Calendar.current
    if !calendar.isDate(day, equalTo: visibleMonth, toGranularity: .month) {
      visibleMonth = calendar.startOfMonth(for: day)
    }
    switch nextPick {
    case .start:
      startDate = day
      endDate = day
      nextPick = .end
    case .end:
      if calendar.compare(day, to: startDate, toGranularity: .day) == .orderedAscending {
        endDate = startDate
        startDate = day
      } else {
        endDate = day
      }
      nextPick = .start
    }
  }

  private func shiftMonth(by value: Int) {
    guard let shifted = Calendar.current.date(byAdding: .month, value: value, to: visibleMonth) else { return }
    visibleMonth = Calendar.current.startOfMonth(for: shifted)
  }
}

private struct JournalSectionView: View {
  @EnvironmentObject private var appState: AppState

  @State private var newEntryContent = ""
  @State private var newEntryMood: JournalMood?
  @State private var newEntryTagList: [String] = []
  @State private var tagInputText = ""
  @State private var addingTag = false

  @State private var editingEntry: JournalEntryEntity?
  @State private var hoveredEntryId: String?
  @State private var selectedDay: Date?
  @State private var selectedTag: String?
  @State private var shownMonth = Calendar.current.startOfMonth(for: Date())
  @State private var width: CGFloat = 900
  @FocusState private var composerFocused: Bool
  @FocusState private var tagFieldFocused: Bool

  private var wide: Bool { width >= 860 }

  var body: some View {
    Group {
      if wide {
        HStack(alignment: .top, spacing: 24) {
          mainColumn
          aside.frame(width: 300)
        }
      } else {
        VStack(alignment: .leading, spacing: 24) {
          mainColumn
          aside
        }
      }
    }
    .frame(maxWidth: .infinity, alignment: .leading)
    .onGeometryChange(for: CGFloat.self) { $0.size.width } action: { width = $0 }
    .onAppear(perform: consumeComposeRequest)
    .onChange(of: appState.journalComposeRequested) { _, _ in consumeComposeRequest() }
    .sheet(item: $editingEntry) { entry in
      JournalEntryEditorView(entry: entry) { updatedTitle, updatedContent, updatedMood, updatedTags in
        Task {
          await appState.updateJournalEntry(
            id: entry.id,
            title: updatedTitle,
            content: updatedContent,
            mood: updatedMood,
            tags: updatedTags
          )
        }
      }
      .serenityDesktopSheetSize(minWidth: 460, minHeight: 380)
    }
  }

  private var mainColumn: some View {
    VStack(alignment: .leading, spacing: 28) {
      composer
      if selectedDay != nil || selectedTag != nil {
        activeFilters
      }
      entriesContent
    }
    .frame(maxWidth: .infinity, alignment: .leading)
  }

  // MARK: Composer

  private func consumeComposeRequest() {
    guard appState.journalComposeRequested else { return }
    appState.journalComposeRequested = false
    DispatchQueue.main.asyncAfter(deadline: .now() + 0.25) { composerFocused = true }
  }

  private var composer: some View {
    VStack(alignment: .leading, spacing: 12) {
      ZStack(alignment: .topLeading) {
        // Sizes the editor to its text so it starts one line tall and grows as you type.
        Text(newEntryContent.isEmpty ? " " : newEntryContent + " ")
          .font(SerenityType.bodyLarge)
          .padding(.horizontal, 5)
          .frame(maxWidth: .infinity, alignment: .leading)
          .opacity(0)
          .accessibilityHidden(true)
        TextEditor(text: $newEntryContent)
          .font(SerenityType.bodyLarge)
          .scrollContentBackground(.hidden)
          .scrollIndicators(.never)
          .focused($composerFocused)
          .accessibilityLabel("New entry")
        if newEntryContent.isEmpty {
          Text("What's on your mind?")
            .font(SerenityType.bodyLarge)
            .foregroundStyle(SerenityPalette.textSecondary)
            .padding(.horizontal, 5)
            .allowsHitTesting(false)
        }
      }
      .frame(minHeight: 26, maxHeight: 320)
      .fixedSize(horizontal: false, vertical: true)

      if addingTag || !newEntryTagList.isEmpty {
        SerenityFlowLayout(spacing: 6) {
          ForEach(newEntryTagList, id: \.self) { tag in
            JournalTagChip(tag: tag) { newEntryTagList.removeAll { $0 == tag } }
          }
          if addingTag {
            TextField("Tag", text: $tagInputText)
              .textFieldStyle(.plain)
              .font(SerenityType.scaledSystem(size: 12))
              .frame(width: 110)
              .focused($tagFieldFocused)
              .onSubmit(commitTag)
              .onChange(of: tagFieldFocused) { _, focused in
                if !focused { commitTag(); addingTag = false }
              }
              .onChange(of: tagInputText) { _, value in
                if value.contains(",") { commitTag() }
              }
          }
        }
      }

      HStack(alignment: .center, spacing: 10) {
        SerenityFlowLayout(spacing: 6) {
          Text("Mood")
            .font(SerenityType.scaledSystem(size: 12))
            .foregroundStyle(SerenityPalette.textSecondary)
            .frame(height: 28)
            .padding(.trailing, 4)
          ForEach(JournalPreview.moods, id: \.self) { mood in
            JournalMoodChip(mood: mood, selected: newEntryMood == mood) {
              newEntryMood = newEntryMood == mood ? nil : mood
            }
          }
          Button {
            addingTag = true
            tagFieldFocused = true
          } label: {
            Text("+ Tag")
              .font(SerenityType.scaledSystem(size: 12))
              .foregroundStyle(SerenityPalette.textSecondary)
              .padding(.horizontal, 10)
              .frame(height: 28)
              .overlay(Capsule().strokeBorder(SerenityPalette.border, style: StrokeStyle(lineWidth: 1, dash: [3, 2])))
              .contentShape(Capsule())
          }
          .buttonStyle(.plain)
          .hoverCursor(.pointingHand)
        }
        Spacer(minLength: 0)
        Button(action: submitNewEntry) {
          HStack(spacing: 6) {
            Text("Save")
#if os(macOS)
            Text("⌘↩").fontWeight(.regular).opacity(0.8)
#endif
          }
        }
        .buttonStyle(SerenityPrimaryButtonStyle())
        .disabled(saveDisabled)
        .hoverCursor(.pointingHand)
        .keyboardShortcut(.return, modifiers: .command)
      }
    }
    .padding(.horizontal, 16)
    .padding(.vertical, 14)
    .serenityPanel(cornerRadius: 14)
  }

  private func commitTag() {
    let trimmed = tagInputText.replacingOccurrences(of: ",", with: "").trimmingCharacters(in: .whitespacesAndNewlines)
    tagInputText = ""
    guard !trimmed.isEmpty, !newEntryTagList.contains(trimmed) else { return }
    newEntryTagList.append(trimmed)
  }

  private func submitNewEntry() {
    guard !saveDisabled else { return }
    let content = newEntryContent
    let mood = newEntryMood
    let tags = tagsIncludingPendingInput(newEntryTagList, input: tagInputText)

    Task {
      let saved = await appState.createJournalEntry(title: "", content: content, mood: mood, tags: tags)
      guard saved else { return }
      newEntryContent = ""
      newEntryMood = nil
      newEntryTagList = []
      tagInputText = ""
      addingTag = false
    }
  }

  private var saveDisabled: Bool {
    newEntryContent.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
  }

  // MARK: Entries

  private var visibleEntries: [JournalEntryEntity] {
    let calendar = Calendar.current
    return JournalPreview.matching(appState.journalEntries, query: appState.journalSearchText).filter { entry in
      (selectedDay.map { calendar.isDate(entry.date, inSameDayAs: $0) } ?? true)
        && (selectedTag.map { tag in entry.tags.contains { $0.caseInsensitiveCompare(tag) == .orderedSame } } ?? true)
    }
  }

  private var activeFilters: some View {
    HStack(spacing: 8) {
      Text("Showing")
        .font(SerenityType.scaledSystem(size: 13))
        .foregroundStyle(SerenityPalette.textSecondary)
      if let selectedDay {
        filterChip(selectedDay.formatted(.dateTime.weekday(.abbreviated).day().month(.abbreviated))) { self.selectedDay = nil }
      }
      if let selectedTag {
        filterChip("#\(selectedTag)") { self.selectedTag = nil }
      }
      Spacer(minLength: 0)
    }
  }

  private func filterChip(_ label: String, clear: @escaping () -> Void) -> some View {
    Button(action: clear) {
      HStack(spacing: 6) {
        Text(label)
        Image(systemName: "xmark")
          .font(SerenityType.scaledSystem(size: 9, weight: .semibold))
      }
      .font(SerenityType.scaledSystem(size: 12, weight: .medium))
      .foregroundStyle(SerenityPalette.textOnInteractiveSurface)
      .padding(.horizontal, 10)
      .frame(height: 26)
      .background(SerenityPalette.activeItemBackground, in: Capsule())
    }
    .buttonStyle(.plain)
    .hoverCursor(.pointingHand)
    .accessibilityLabel("Clear filter \(label)")
  }

  @ViewBuilder
  private var entriesContent: some View {
    let entries = visibleEntries
    if entries.isEmpty {
      VStack(spacing: 8) {
        Image(systemName: "book.closed")
          .font(SerenityType.scaledSystem(size: 32, weight: .regular))
          .foregroundStyle(SerenityPalette.textSecondary)
        Text(appState.journalEntries.isEmpty ? "No entries yet" : "No entries match")
          .font(SerenityType.bodyLarge.weight(.semibold))
        Text(appState.journalEntries.isEmpty ? "Your reflections will appear here." : "Try another day, tag or search.")
          .font(SerenityType.body)
          .foregroundStyle(SerenityPalette.textSecondary)
      }
      .frame(maxWidth: .infinity)
      .padding(.vertical, 36)
    } else {
      ForEach(JournalPreview.groupedByDay(entries), id: \.day) { group in
        VStack(alignment: .leading, spacing: 10) {
          let heading = JournalPreview.dayHeading(group.day)
          HStack(alignment: .firstTextBaseline, spacing: 10) {
            Text(heading.title)
              .font(SerenityType.body.weight(.semibold))
            Text(heading.date)
              .font(SerenityType.scaledSystem(size: 13))
              .foregroundStyle(SerenityPalette.textSecondary)
          }
          .padding(.horizontal, 2)
          .accessibilityAddTraits(.isHeader)
          ForEach(group.entries) { entry in
            entryRow(entry)
          }
        }
      }
    }
  }

  private func entryRow(_ entry: JournalEntryEntity) -> some View {
    let standupItems = JournalPreview.isStandup(entry) ? JournalPreview.standupItems(entry.content) : []
    return HStack(alignment: .top, spacing: 14) {
      VStack(alignment: .leading, spacing: 8) {
        Text(entry.date.formatted(date: .omitted, time: .shortened))
          .font(SerenityType.scaledSystem(size: 13).monospacedDigit())
          .foregroundStyle(SerenityPalette.textSecondary)
        if let mood = entry.mood {
          JournalMoodLabel(mood: mood)
        }
      }
      .frame(width: 72, alignment: .leading)
      .padding(.top, 2)

      VStack(alignment: .leading, spacing: 8) {
        HStack(spacing: 8) {
          if !standupItems.isEmpty {
            Text("STAND-UP")
              .font(SerenityType.scaledSystem(size: 11, weight: .semibold))
              .tracking(0.4)
              .foregroundStyle(SerenityPalette.accent)
              .padding(.horizontal, 7)
              .padding(.vertical, 3)
              .background(SerenityPalette.accent.opacity(0.12), in: RoundedRectangle(cornerRadius: 6, style: .continuous))
          }
          Text(displayTitle(for: entry))
            .font(SerenityType.bodyLarge.weight(.semibold))
            .foregroundStyle(SerenityPalette.textPrimary)
            .lineLimit(1)
          if entry.pinned {
            Image(systemName: "pin.fill")
              .font(SerenityType.scaledSystem(size: 11))
              .foregroundStyle(SerenityPalette.attention)
              .accessibilityLabel("Pinned")
          }
          Spacer(minLength: 0)
          rowActions(entry)
        }

        if !standupItems.isEmpty {
          VStack(alignment: .leading, spacing: 6) {
            ForEach(Array(standupItems.prefix(4).enumerated()), id: \.offset) { _, item in
              JournalStandupItemRow(item: item)
            }
          }
        } else if !entry.content.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
          Text(JournalPreview.inline(entry.content))
            .font(SerenityType.bodyMedium.weight(.regular))
            .foregroundStyle(SerenityPalette.textSecondary)
            .lineLimit(2)
            .frame(maxWidth: .infinity, alignment: .leading)
        }

        if !entry.tags.isEmpty {
          SerenityFlowLayout(spacing: 6) {
            ForEach(entry.tags, id: \.self) { tag in
              Text("#\(tag)")
                .font(SerenityType.scaledSystem(size: 12))
                .foregroundStyle(SerenityPalette.textSecondary)
                .padding(.horizontal, 8)
                .padding(.vertical, 3)
                .background(SerenityPalette.panelBackgroundRaised, in: RoundedRectangle(cornerRadius: 6, style: .continuous))
            }
          }
        }

        let focused = appState.focusMinutes(onJournalEntry: entry.id)
        if focused > 0 {
          Label("From \(TodayBriefing.durationText(minutes: focused)) of focus", systemImage: "timer")
            .font(SerenityType.caption)
            .foregroundStyle(SerenityPalette.textSecondary)
        }
      }
      .frame(maxWidth: .infinity, alignment: .leading)
    }
    .padding(16)
    .background(SerenityPalette.panelBackground, in: RoundedRectangle(cornerRadius: 14, style: .continuous))
    .overlay(
      RoundedRectangle(cornerRadius: 14, style: .continuous)
        .stroke(SerenityPalette.thinBorder, lineWidth: 1)
    )
    .contentShape(Rectangle())
    .onTapGesture(count: 2) { editingEntry = entry }
    .onHover { isHovering in
      hoveredEntryId = isHovering ? entry.id : nil
    }
  }

  private func rowActions(_ entry: JournalEntryEntity) -> some View {
    HStack(spacing: 2) {
      rowAction(systemName: entry.pinned ? "pin.slash" : "pin", label: entry.pinned ? "Unpin" : "Pin") {
        Task { await appState.toggleJournalPin(id: entry.id) }
      }
      rowAction(systemName: "pencil", label: "Edit") {
        editingEntry = entry
      }
      rowAction(systemName: "trash", label: "Delete") {
        Task { await appState.deleteJournalEntry(id: entry.id) }
      }
    }
    .opacity(hoveredEntryId == entry.id ? 1 : 0)
    .animation(.easeOut(duration: 0.12), value: hoveredEntryId)
  }

  private func rowAction(systemName: String, label: String, action: @escaping () -> Void) -> some View {
    Button(action: action) {
      Image(systemName: systemName)
        .font(SerenityType.scaledSystem(size: 12, weight: .medium))
        .frame(width: 24, height: 24)
        .foregroundStyle(SerenityPalette.textSecondary)
        .contentShape(Rectangle())
    }
    .buttonStyle(.plain)
    .hoverCursor(.pointingHand)
    .accessibilityLabel(label)
  }

  private func displayTitle(for entry: JournalEntryEntity) -> String {
    if let title = entry.title, !title.isEmpty { return title }
    return "Untitled entry"
  }

  // MARK: Aside

  private var aside: some View {
    VStack(alignment: .leading, spacing: 16) {
      JournalMonthCalendar(
        month: $shownMonth,
        selectedDay: $selectedDay,
        daysWithEntries: Set(appState.journalEntries.map { Calendar.current.startOfDay(for: $0.date) })
      )
      let tags = JournalPreview.tagCounts(appState.journalEntries)
      if !tags.isEmpty {
        VStack(alignment: .leading, spacing: 10) {
          Text("Tags")
            .font(SerenityType.body.weight(.semibold))
          SerenityFlowLayout(spacing: 6) {
            ForEach(tags, id: \.tag) { item in
              let selected = selectedTag?.caseInsensitiveCompare(item.tag) == .orderedSame
              Button {
                selectedTag = selected ? nil : item.tag
              } label: {
                HStack(spacing: 4) {
                  Text("#\(item.tag)")
                    .foregroundStyle(selected ? SerenityPalette.textOnInteractiveSurface : SerenityPalette.textPrimary)
                  Text("\(item.count)")
                    .foregroundStyle(SerenityPalette.textSecondary)
                }
                .font(SerenityType.scaledSystem(size: 12))
                .padding(.horizontal, 10)
                .frame(height: 28)
                .background(selected ? SerenityPalette.activeItemBackground : SerenityPalette.panelBackgroundRaised, in: RoundedRectangle(cornerRadius: 8, style: .continuous))
                .overlay(RoundedRectangle(cornerRadius: 8, style: .continuous).stroke(selected ? SerenityPalette.accent.opacity(0.5) : SerenityPalette.thinBorder, lineWidth: 1))
                .contentShape(Rectangle())
              }
              .buttonStyle(.plain)
              .hoverCursor(.pointingHand)
              .accessibilityAddTraits(selected ? .isSelected : [])
            }
          }
        }
        .padding(16)
        .frame(maxWidth: .infinity, alignment: .leading)
        .serenityPanel(cornerRadius: 14)
      }
    }
  }
}

/// Children share one row in equal columns, dropping to fewer columns only when each would be under `minimumWidth`.
private struct EqualColumns: Layout {
  var minimumWidth: CGFloat
  var spacing: CGFloat

  private func columns(_ width: CGFloat, count: Int) -> Int {
    guard count > 0 else { return 1 }
    return max(1, min(count, Int((width + spacing) / (minimumWidth + spacing))))
  }

  private func rows(width: CGFloat, subviews: Subviews) -> (columns: Int, columnWidth: CGFloat, heights: [CGFloat]) {
    let cols = columns(width, count: subviews.count)
    let columnWidth = (width - spacing * CGFloat(cols - 1)) / CGFloat(cols)
    let sizes = subviews.map { $0.sizeThatFits(ProposedViewSize(width: columnWidth, height: nil)).height }
    let heights = stride(from: 0, to: sizes.count, by: cols).map { sizes[$0..<min($0 + cols, sizes.count)].max() ?? 0 }
    return (cols, columnWidth, heights)
  }

  func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
    let width = proposal.width ?? (minimumWidth + spacing) * CGFloat(subviews.count) - spacing
    let layout = rows(width: width, subviews: subviews)
    return CGSize(width: width, height: layout.heights.reduce(0, +) + spacing * CGFloat(max(layout.heights.count - 1, 0)))
  }

  func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
    let layout = rows(width: bounds.width, subviews: subviews)
    var y = bounds.minY
    for (row, height) in layout.heights.enumerated() {
      for column in 0..<layout.columns {
        let index = row * layout.columns + column
        guard index < subviews.count else { break }
        let x = bounds.minX + CGFloat(column) * (layout.columnWidth + spacing)
        subviews[index].place(at: CGPoint(x: x, y: y), proposal: ProposedViewSize(width: layout.columnWidth, height: height))
      }
      y += height + spacing
    }
  }
}

/// Vocabulary as removable chips; still stored as one comma-separated string.
private struct VoiceVocabularyField: View {
  @Binding var vocabulary: String
  @State private var input = ""

  static func words(_ vocabulary: String) -> [String] {
    vocabulary.split(separator: ",").map { $0.trimmingCharacters(in: .whitespaces) }.filter { !$0.isEmpty }
  }

  var body: some View {
    let words = Self.words(vocabulary)
    SerenityFlowLayout(spacing: 6) {
      ForEach(words, id: \.self) { word in
        HStack(spacing: 4) {
          Text(word)
            .font(SerenityType.scaledSystem(size: 13))
            .foregroundStyle(SerenityPalette.textPrimary)
          Button {
            vocabulary = words.filter { $0 != word }.joined(separator: ", ")
          } label: {
            Image(systemName: "xmark")
              .font(SerenityType.scaledSystem(size: 9, weight: .semibold))
              .foregroundStyle(SerenityPalette.textSecondary)
              .frame(width: 22, height: 22)
              .contentShape(Rectangle())
          }
          .buttonStyle(.plain)
          .hoverCursor(.pointingHand)
          .accessibilityLabel("Remove \(word)")
        }
        .padding(.leading, 10)
        .padding(.trailing, 4)
        .frame(height: 30)
        .background(SerenityPalette.headerIconBackground, in: RoundedRectangle(cornerRadius: 8, style: .continuous))
      }
      TextField(words.isEmpty ? "Add a name or term, then Return" : "Add another", text: $input)
        .textFieldStyle(.plain)
        .font(SerenityType.scaledSystem(size: 14))
        .frame(minWidth: 200, minHeight: 30)
        .padding(.horizontal, 6)
        .onSubmit(add)
        .onChange(of: input) { _, value in
          if value.contains(",") { add() }
        }
    }
    .padding(.horizontal, 8)
    .padding(.vertical, 7)
    .frame(maxWidth: .infinity, minHeight: 46, alignment: .leading)
    .background(SerenityPalette.inputBackground, in: RoundedRectangle(cornerRadius: 10, style: .continuous))
    .overlay(RoundedRectangle(cornerRadius: 10, style: .continuous).stroke(SerenityPalette.border, lineWidth: 1))
  }

  private func add() {
    let current = Self.words(vocabulary)
    let new = Self.words(input).filter { word in !current.contains { $0.caseInsensitiveCompare(word) == .orderedSame } }
    input = ""
    guard !new.isEmpty else { return }
    vocabulary = (current + new).joined(separator: ", ")
  }
}

/// The journal page's title-row extras: entry counts and the search field.
struct JournalHeaderSummary: View {
  @EnvironmentObject private var appState: AppState

  var body: some View {
    let thisMonth = appState.journalEntries.filter { Calendar.current.isDate($0.date, equalTo: Date(), toGranularity: .month) }.count
    let total = appState.journalEntries.count
    Text("\(total) \(total == 1 ? "entry" : "entries") · \(thisMonth) this month")
      .font(SerenityType.scaledSystem(size: 13))
      .foregroundStyle(SerenityPalette.textSecondary)
  }
}

struct JournalSearchField: View {
  @EnvironmentObject private var appState: AppState

  var body: some View {
    HStack(spacing: 8) {
      Image(systemName: "magnifyingglass")
        .font(SerenityType.scaledSystem(size: 13, weight: .medium))
        .foregroundStyle(SerenityPalette.textSecondary)
      TextField("Search entries", text: $appState.journalSearchText)
        .textFieldStyle(.plain)
        .font(SerenityType.scaledSystem(size: 14))
      if !appState.journalSearchText.isEmpty {
        Button {
          appState.journalSearchText = ""
        } label: {
          Image(systemName: "xmark.circle.fill")
            .foregroundStyle(SerenityPalette.textSecondary)
        }
        .buttonStyle(.plain)
        .accessibilityLabel("Clear search")
      }
    }
    .padding(.horizontal, 12)
    .frame(width: 280, height: 38)
    .background(SerenityPalette.inputBackground, in: RoundedRectangle(cornerRadius: 10, style: .continuous))
    .overlay(RoundedRectangle(cornerRadius: 10, style: .continuous).stroke(SerenityPalette.thinBorder, lineWidth: 1))
  }
}

private struct JournalMoodChip: View {
  let mood: JournalMood
  let selected: Bool
  let action: () -> Void

  var body: some View {
    Button(action: action) {
      HStack(spacing: 6) {
        Circle().fill(JournalPreview.color(for: mood)).frame(width: 8, height: 8)
        Text(JournalPreview.title(for: mood))
      }
      .font(SerenityType.scaledSystem(size: 12, weight: selected ? .semibold : .regular))
      .foregroundStyle(selected ? SerenityPalette.textOnInteractiveSurface : SerenityPalette.textPrimary)
      .padding(.horizontal, 10)
      .frame(height: 28)
      .background(Capsule().fill(selected ? SerenityPalette.activeItemBackground : Color.clear))
      .overlay(Capsule().strokeBorder(selected ? SerenityPalette.accent.opacity(0.5) : SerenityPalette.thinBorder, lineWidth: 1))
      .contentShape(Capsule())
    }
    .buttonStyle(.plain)
    .hoverCursor(.pointingHand)
    .accessibilityLabel("Mood: \(JournalPreview.title(for: mood))")
    .accessibilityAddTraits(selected ? .isSelected : [])
  }
}

private struct JournalMoodLabel: View {
  let mood: JournalMood

  var body: some View {
    HStack(spacing: 6) {
      Circle().fill(JournalPreview.color(for: mood)).frame(width: 8, height: 8)
      Text(JournalPreview.title(for: mood))
    }
    .font(SerenityType.scaledSystem(size: 12))
    .foregroundStyle(SerenityPalette.textSecondary)
    .accessibilityElement(children: .combine)
  }
}

private struct JournalTagChip: View {
  let tag: String
  let remove: () -> Void

  var body: some View {
    HStack(spacing: 6) {
      Text("#\(tag)")
        .font(SerenityType.scaledSystem(size: 12))
        .foregroundStyle(SerenityPalette.textPrimary)
      Button(action: remove) {
        Image(systemName: "xmark")
          .font(SerenityType.scaledSystem(size: 9, weight: .semibold))
          .foregroundStyle(SerenityPalette.textSecondary)
      }
      .buttonStyle(.plain)
      .accessibilityLabel("Remove \(tag)")
    }
    .padding(.horizontal, 8)
    .frame(height: 24)
    .background(SerenityPalette.panelBackgroundRaised, in: RoundedRectangle(cornerRadius: 6, style: .continuous))
  }
}

private struct JournalStandupItemRow: View {
  let item: JournalPreview.StandupItem

  var body: some View {
    HStack(alignment: .firstTextBaseline, spacing: 10) {
      if let label = item.label {
        Text(label)
          .font(SerenityType.scaledSystem(size: 11, weight: .bold))
          .foregroundStyle(badgeColor)
          .padding(.horizontal, 6)
          .frame(minHeight: 20)
          .background(badgeColor.opacity(0.14), in: RoundedRectangle(cornerRadius: 5, style: .continuous))
      }
      (Text(item.title).fontWeight(.semibold).foregroundColor(SerenityPalette.textPrimary)
        + Text(item.text.isEmpty ? "" : " — ").foregroundColor(SerenityPalette.textSecondary)
        + Text(JournalPreview.inline(item.text)).foregroundColor(SerenityPalette.textSecondary))
        .font(SerenityType.bodyMedium.weight(.regular))
        .lineLimit(2)
        .frame(maxWidth: .infinity, alignment: .leading)
    }
  }

  private var badgeColor: Color {
    switch item.label?.uppercased() {
    case "P0": return Color.red.opacity(0.9)
    case "P1", "P2", "P3": return SerenityPalette.attention
    default: return SerenityPalette.textSecondary
    }
  }
}

/// Month grid: dots mark days with entries; choosing a day filters the list to it.
private struct JournalMonthCalendar: View {
  @Binding var month: Date
  @Binding var selectedDay: Date?
  let daysWithEntries: Set<Date>

  private let calendar = Calendar.current
  private static let mondayFirst = [2, 3, 4, 5, 6, 7, 1]

  var body: some View {
    let columns = Array(repeating: GridItem(.flexible(minimum: 24), spacing: 2), count: 7)
    VStack(alignment: .leading, spacing: 12) {
      HStack {
        Text(month.formatted(.dateTime.month(.wide).year()))
          .font(SerenityType.body.weight(.semibold))
        Spacer()
        stepButton("chevron.left", label: "Previous month", by: -1)
        stepButton("chevron.right", label: "Next month", by: 1)
      }
      LazyVGrid(columns: columns, spacing: 2) {
        ForEach(Self.mondayFirst, id: \.self) { weekday in
          Text(calendar.veryShortStandaloneWeekdaySymbols[weekday - 1])
            .font(SerenityType.scaledSystem(size: 11))
            .foregroundStyle(SerenityPalette.textSecondary)
            .padding(.bottom, 4)
        }
        ForEach(Array(cells.enumerated()), id: \.offset) { _, day in
          if let day {
            dayCell(day)
          } else {
            Color.clear.frame(height: 36)
          }
        }
      }
      Text("Click a day to see only its entries.")
        .font(SerenityType.scaledSystem(size: 12))
        .foregroundStyle(SerenityPalette.textSecondary)
    }
    .padding(16)
    .frame(maxWidth: .infinity, alignment: .leading)
    .serenityPanel(cornerRadius: 14)
  }

  private var cells: [Date?] {
    guard let range = calendar.range(of: .day, in: .month, for: month) else { return [] }
    let leading = (calendar.component(.weekday, from: month) + 5) % 7
    let days = range.compactMap { calendar.date(byAdding: .day, value: $0 - 1, to: month) }
    return Array(repeating: nil, count: leading) + days.map { Optional($0) }
  }

  private func dayCell(_ day: Date) -> some View {
    let isToday = calendar.isDateInToday(day)
    let has = daysWithEntries.contains(day)
    let selected = selectedDay.map { calendar.isDate($0, inSameDayAs: day) } ?? false
    let number = calendar.component(.day, from: day)
    return Button {
      selectedDay = selected ? nil : day
    } label: {
      VStack(spacing: 2) {
        Text("\(number)")
          .font(SerenityType.scaledSystem(size: 13, weight: isToday || selected ? .semibold : .regular))
        Circle()
          .fill(has ? (isToday ? SerenityPalette.primaryActionForeground : SerenityPalette.accent) : Color.clear)
          .frame(width: 4, height: 4)
      }
      .foregroundStyle(
        isToday ? SerenityPalette.primaryActionForeground
          : selected ? SerenityPalette.textOnInteractiveSurface
          : has ? SerenityPalette.textPrimary : SerenityPalette.textSecondary
      )
      .frame(maxWidth: .infinity, minHeight: 36)
      .background(
        RoundedRectangle(cornerRadius: 8, style: .continuous)
          .fill(isToday ? SerenityPalette.primaryActionBackground : selected ? SerenityPalette.activeItemBackground : Color.clear)
      )
      .overlay(
        RoundedRectangle(cornerRadius: 8, style: .continuous)
          .stroke(selected ? SerenityPalette.accent : Color.clear, lineWidth: 1.5)
      )
      .contentShape(Rectangle())
    }
    .buttonStyle(.plain)
    .hoverCursor(.pointingHand)
    .accessibilityLabel(day.formatted(date: .complete, time: .omitted) + (has ? ", has entries" : ""))
    .accessibilityAddTraits(selected ? .isSelected : [])
  }

  private func stepButton(_ symbol: String, label: String, by months: Int) -> some View {
    Button {
      month = calendar.date(byAdding: .month, value: months, to: month) ?? month
    } label: {
      Image(systemName: symbol)
        .font(SerenityType.scaledSystem(size: 11, weight: .semibold))
        .foregroundStyle(SerenityPalette.textPrimary)
        .frame(width: 28, height: 28)
        .background(SerenityPalette.panelBackgroundRaised, in: RoundedRectangle(cornerRadius: 8, style: .continuous))
        .contentShape(Rectangle())
    }
    .buttonStyle(.plain)
    .hoverCursor(.pointingHand)
    .accessibilityLabel(label)
  }
}

/// How journal entries read in lists: Markdown rendered inline, stand-ups split into their items.
enum JournalPreview {
  struct StandupItem: Equatable {
    var label: String?
    var title: String
    var text: String
  }

  static let moods: [JournalMood] = [.happy, .excited, .neutral, .stressed, .sad]

  static func title(for mood: JournalMood) -> String {
    mood.rawValue.capitalized
  }

  static func color(for mood: JournalMood) -> Color {
    switch mood {
    case .happy: return SerenityPalette.routineAccent
    case .neutral: return SerenityPalette.textSecondary
    case .sad: return SerenityPalette.accent
    case .excited: return SerenityPalette.attention
    case .stressed: return Color.red.opacity(0.8)
    }
  }

  /// Block Markdown (headings, list and quote markers) flattened to one run of text, inline styles kept.
  static func inline(_ content: String) -> AttributedString {
    let flattened = flatten(plainLines(content))
    let options = AttributedString.MarkdownParsingOptions(interpretedSyntax: .inlineOnlyPreservingWhitespace)
    return (try? AttributedString(markdown: flattened, options: options)) ?? AttributedString(flattened)
  }

  /// Lines run together; one without closing punctuation gets a dot so a heading doesn't merge into its paragraph.
  static func flatten(_ lines: [String]) -> String {
    lines.enumerated().reduce(into: "") { result, pair in
      guard pair.offset > 0 else { result = pair.element; return }
      let ends = result.last.map { ".!?:;,…".contains($0) } ?? true
      result += (ends ? " " : " · ") + pair.element
    }
  }

  static func plainLines(_ content: String) -> [String] {
    content.components(separatedBy: .newlines).compactMap { raw in
      var line = raw.trimmingCharacters(in: .whitespaces)
      for pattern in [#"^#{1,6}\s+"#, #"^>\s?"#, #"^[-*+]\s+\[[ xX]\]\s+"#, #"^[-*+]\s+"#, #"^\d+[.)]\s+"#] {
        if let range = line.range(of: pattern, options: .regularExpression) {
          line.removeSubrange(range)
        }
      }
      return line.isEmpty || line.range(of: #"^([-*_]\s*){3,}$"#, options: .regularExpression) != nil ? nil : line
    }
  }

  static func isStandup(_ entry: JournalEntryEntity) -> Bool {
    entry.tags.contains { $0.caseInsensitiveCompare("standup") == .orderedSame }
  }

  /// Paragraphs that open with a bold line such as `**P0 · Fix tagging**`; empty when the text has none.
  static func standupItems(_ content: String) -> [StandupItem] {
    let blocks = content.replacingOccurrences(of: "\r\n", with: "\n").components(separatedBy: "\n\n")
    let items: [StandupItem] = blocks.compactMap { block in
      let lines = block.split(separator: "\n", omittingEmptySubsequences: true).map { String($0).trimmingCharacters(in: .whitespaces) }
      guard let first = lines.first, first.hasPrefix("**"), first.hasSuffix("**"), first.count > 4 else { return nil }
      let heading = String(first.dropFirst(2).dropLast(2)).trimmingCharacters(in: .whitespaces)
      let parts = heading.components(separatedBy: " · ")
      let label = parts.count > 1 ? parts[0] : nil
      let title = parts.count > 1 ? parts.dropFirst().joined(separator: " · ") : heading
      return StandupItem(label: label, title: title, text: flatten(plainLines(lines.dropFirst().joined(separator: "\n"))))
    }
    return items
  }

  static func matching(_ entries: [JournalEntryEntity], query: String) -> [JournalEntryEntity] {
    let needle = query.trimmingCharacters(in: .whitespacesAndNewlines)
    guard !needle.isEmpty else { return entries }
    return entries.filter { entry in
      (entry.title ?? "").localizedCaseInsensitiveContains(needle)
        || entry.content.localizedCaseInsensitiveContains(needle)
        || entry.tags.contains { $0.localizedCaseInsensitiveContains(needle) }
    }
  }

  static func groupedByDay(_ entries: [JournalEntryEntity], calendar: Calendar = .current) -> [(day: Date, entries: [JournalEntryEntity])] {
    Dictionary(grouping: entries) { calendar.startOfDay(for: $0.date) }
      .map { (day: $0.key, entries: $0.value.sorted { $0.date > $1.date }) }
      .sorted { $0.day > $1.day }
  }

  /// "Today" / "Yesterday" / a weekday this week, else the weekday, with the date beside it.
  static func dayHeading(_ day: Date, now: Date = Date(), calendar: Calendar = .current) -> (title: String, date: String) {
    let full = day.formatted(.dateTime.weekday(.wide).day().month(.wide))
    let short = day.formatted(.dateTime.day().month(.wide))
    if calendar.isDate(day, inSameDayAs: now) { return ("Today", full) }
    if let yesterday = calendar.date(byAdding: .day, value: -1, to: now), calendar.isDate(day, inSameDayAs: yesterday) {
      return ("Yesterday", full)
    }
    let sameYear = calendar.isDate(day, equalTo: now, toGranularity: .year)
    return (day.formatted(.dateTime.weekday(.wide)), sameYear ? short : day.formatted(.dateTime.day().month(.wide).year()))
  }

  static func tagCounts(_ entries: [JournalEntryEntity]) -> [(tag: String, count: Int)] {
    var counts: [String: (tag: String, count: Int)] = [:]
    for tag in entries.flatMap(\.tags) {
      let key = tag.lowercased()
      counts[key] = (counts[key]?.tag ?? tag, (counts[key]?.count ?? 0) + 1)
    }
    return counts.values.sorted { $0.count != $1.count ? $0.count > $1.count : $0.tag < $1.tag }
  }
}

private struct GoalEditorTarget: Identifiable {
  let goal: GoalEntity?
  var id: String { goal?.id ?? "new" }
}

private struct GoalsSectionView: View {
  @EnvironmentObject private var appState: AppState
  @State private var editorTarget: GoalEditorTarget?
  @State private var expandedGoalID: String?

  var body: some View {
    let reports = appState.goalReports()
    let active = reports.filter { $0.goal.status != .completed }
    let finished = reports.filter { $0.goal.status == .completed }

    VStack(alignment: .leading, spacing: 18) {
      HStack(alignment: .center, spacing: 12) {
        Text("What you're working toward")
          .font(SerenityType.body)
          .foregroundStyle(SerenityPalette.textSecondary)
          .lineLimit(1)
        Spacer(minLength: 8)
        Button("Weekly review") {
          appState.setSection(.review)
        }
        .buttonStyle(SerenitySecondaryButtonStyle())
        .hoverCursor(.pointingHand)
        Button {
          editorTarget = GoalEditorTarget(goal: nil)
        } label: {
          Label("New goal", systemImage: "plus")
        }
        .buttonStyle(SerenityPrimaryButtonStyle())
        .hoverCursor(.pointingHand)
      }

      if reports.isEmpty {
        VStack(spacing: 8) {
          Image(systemName: "target")
            .font(SerenityType.scaledSystem(size: 28, weight: .regular))
            .foregroundStyle(SerenityPalette.textSecondary.opacity(0.65))
          Text("No goals yet")
            .font(SerenityType.bodyLarge.weight(.medium))
          Text("A finish line, a weekly or monthly habit, or an area to keep alive.")
            .font(SerenityType.body)
            .foregroundStyle(SerenityPalette.textSecondary)
            .multilineTextAlignment(.center)
            .frame(maxWidth: 440)
          Button("Create your first goal") {
            editorTarget = GoalEditorTarget(goal: nil)
          }
          .buttonStyle(SerenityPrimaryButtonStyle())
          .hoverCursor(.pointingHand)
          .padding(.top, 6)
        }
        .frame(maxWidth: .infinity)
        .padding(.vertical, 32)
        .routinePanel()
      } else {
        VStack(alignment: .leading, spacing: 8) {
          GoalSummaryPills(reports: active)
          if active.contains(where: { $0.kind != .area && !$0.needsSetup }) {
            Label("The short line on each bar is where an even pace puts you today.", systemImage: "info.circle")
              .font(SerenityType.caption)
              .foregroundStyle(SerenityPalette.textSecondary)
          }
        }
        ForEach(GoalKind.allCases, id: \.self) { kind in
          let group = active.filter { $0.kind == kind }
          if !group.isEmpty {
            goalGroup(title: kind.groupTitle, note: kind.groupNote, reports: group)
          }
        }
        if !finished.isEmpty {
          goalGroup(title: "Finished", note: nil, reports: finished)
        }
      }
    }
    .onAppear {
      if let id = appState.focusedGoalID {
        expandedGoalID = id
        appState.focusedGoalID = nil
      }
    }
    .sheet(item: $editorTarget) { target in
      GoalEditorSheet(goal: target.goal, projects: appState.projects.filter { !$0.archived }, routines: appState.routines.filter { !$0.archived }) { draft in
        Task {
          if let goal = target.goal {
            await appState.updateGoal(id: goal.id, with: draft)
          } else {
            await appState.createGoal(draft)
          }
        }
      }
    }
  }

  private func goalGroup(title: String, note: String?, reports: [GoalReport]) -> some View {
    VStack(alignment: .leading, spacing: 0) {
      HStack(alignment: .firstTextBaseline, spacing: 10) {
        Text(title.uppercased())
          .font(SerenityType.scaledSystem(size: 11, weight: .semibold))
          .tracking(0.9)
          .foregroundStyle(SerenityPalette.textSecondary)
        if let note {
          Text(note)
            .font(SerenityType.caption)
            .foregroundStyle(SerenityPalette.textSecondary)
        }
      }
      .padding(.horizontal, 16)
      .padding(.top, 14)
      .padding(.bottom, 4)

      ForEach(Array(reports.enumerated()), id: \.element.id) { index, report in
        if index > 0 {
          Rectangle()
            .fill(SerenityPalette.thinBorder)
            .frame(height: 1)
            .padding(.horizontal, 16)
        }
        GoalRow(
          report: report,
          expanded: expandedGoalID == report.id,
          onToggle: {
            withAnimation(.easeOut(duration: 0.15)) {
              expandedGoalID = expandedGoalID == report.id ? nil : report.id
            }
          },
          onEdit: { editorTarget = GoalEditorTarget(goal: report.goal) }
        )
      }
    }
    .padding(.bottom, 6)
    .routinePanel()
  }
}

/// How the goals stand at a glance; only counts that aren't zero.
struct GoalSummaryPills: View {
  let reports: [GoalReport]

  var body: some View {
    let timed = reports.filter { $0.kind != .area && !$0.isPaused && !$0.needsSetup && $0.goal.status == .active }
    let onPace = timed.filter { !$0.needsAttention }.count
    let behind = timed.filter(\.needsAttention).count
    let quiet = reports.filter(\.isQuiet).count
    let paused = reports.filter(\.isPaused).count
    let setup = reports.filter(\.needsSetup).count
    let pills: [(String, Color)] = [
      onPace > 0 ? ("\(onPace) on pace or ahead", SerenityPalette.accent) : nil,
      behind > 0 ? ("\(behind) behind", SerenityPalette.attention) : nil,
      quiet > 0 ? (quiet == 1 ? "1 quiet area" : "\(quiet) quiet areas", SerenityPalette.attention) : nil,
      paused > 0 ? ("\(paused) paused this week", SerenityPalette.textSecondary) : nil,
      setup > 0 ? ("\(setup) need\(setup == 1 ? "s" : "") setup", SerenityPalette.textSecondary) : nil,
    ].compactMap { $0 }

    if !pills.isEmpty {
      HStack(spacing: 8) {
        ForEach(pills, id: \.0) { pill in
          GoalStatusPill(text: pill.0, tint: pill.1)
        }
      }
      .accessibilityElement(children: .combine)
    }
  }
}

private struct GoalStatusPill: View {
  let text: String
  let tint: Color

  var body: some View {
    Text(text)
      .font(SerenityType.caption.weight(.semibold))
      .foregroundStyle(tint)
      .lineLimit(1)
      .padding(.horizontal, 10)
      .frame(height: 24)
      .background(tint.opacity(0.14), in: Capsule())
  }
}

/// Four weeks of an area's activity, one square a day, today last.
struct GoalActivityStrip: View {
  let days: [Int]

  var body: some View {
    HStack(spacing: 3) {
      ForEach(Array(days.enumerated()), id: \.offset) { _, count in
        RoundedRectangle(cornerRadius: 3, style: .continuous)
          .fill(count == 0 ? SerenityPalette.border : SerenityPalette.routineAccent.opacity(count > 1 ? 1 : 0.5))
          .frame(width: 10, height: 10)
      }
    }
    .accessibilityElement(children: .ignore)
    .accessibilityLabel("Active on \(days.filter { $0 > 0 }.count) of the last \(days.count) days")
  }
}

private struct GoalRow: View {
  @EnvironmentObject private var appState: AppState
  @Environment(\.serenityCompactLayout) private var compactLayout

  let report: GoalReport
  let expanded: Bool
  let onToggle: () -> Void
  let onEdit: () -> Void

  @State private var logOpen = false

  var body: some View {
    VStack(alignment: .leading, spacing: 12) {
      if compactLayout {
        VStack(alignment: .leading, spacing: 10) {
          titleColumn
          progressColumn
          actionColumn
        }
      } else {
        HStack(alignment: .center, spacing: 20) {
          titleColumn
            .frame(maxWidth: .infinity, alignment: .leading)
          progressColumn
            .frame(maxWidth: .infinity, alignment: .leading)
            .layoutPriority(1)
          actionColumn
            .frame(minWidth: 150, alignment: .trailing)
        }
      }

      if logOpen {
        GoalLogPanel(report: report) { logOpen = false }
      }

      if expanded {
        detail
      }
    }
    .padding(.horizontal, 16)
    .padding(.vertical, 14)
  }

  private var titleColumn: some View {
    Button(action: onToggle) {
      VStack(alignment: .leading, spacing: 4) {
        HStack(alignment: .firstTextBaseline, spacing: 6) {
          Text(report.goal.title)
            .font(SerenityType.bodyLarge.weight(.medium))
            .foregroundStyle(SerenityPalette.textPrimary)
            .lineLimit(2)
          Image(systemName: expanded ? "chevron.down" : "chevron.right")
            .font(SerenityType.scaledSystem(size: 10, weight: .semibold))
            .foregroundStyle(SerenityPalette.textSecondary)
          if report.goal.status == .paused {
            Text("Paused")
              .font(SerenityType.caption)
              .foregroundStyle(SerenityPalette.textSecondary)
          }
        }
        Text(sourceText)
          .font(SerenityType.caption)
          .foregroundStyle(report.needsSetup ? SerenityPalette.attention : SerenityPalette.textSecondary)
          .lineLimit(2)
      }
      .contentShape(Rectangle())
    }
    .buttonStyle(.plain)
    .hoverCursor(.pointingHand)
    .accessibilityHint(expanded ? "Hide details" : "Show details")
  }

  private var sourceText: String {
    let config = report.goal.config
    let project = config.projectId.flatMap { id in appState.projects.first { $0.id == id }?.name }
    let routine = config.routineId.flatMap { id in appState.routines.first { $0.id == id }?.title }
    var line = report.sourceLine(projectName: project, routineName: routine)
    if report.isManual, !report.needsSetup, let last = report.lastCheckIn {
      line += " · last: \(report.amountPhrase(last.amount)) \(GoalRow.when(last.date))"
    }
    return line
  }

  static func when(_ date: Date) -> String {
    let calendar = Calendar.current
    if calendar.isDateInToday(date) { return "today" }
    if calendar.isDateInYesterday(date) { return "yesterday" }
    return date.formatted(.dateTime.day().month(.abbreviated))
  }

  @ViewBuilder
  private var progressColumn: some View {
    VStack(alignment: .leading, spacing: 8) {
      if report.needsSetup {
        Capsule()
          .strokeBorder(SerenityPalette.textSecondary.opacity(0.4), style: StrokeStyle(lineWidth: 1, dash: [4, 3]))
          .frame(height: 8)
        Text("Pick what moves it: an amount you log, a routine you tick, or tasks in a project.")
      } else if report.kind == .area {
        GoalActivityStrip(days: report.activityDays)
        Text(report.paceLine())
      } else {
        GoalPaceBar(fraction: report.fraction, expected: report.isPaused ? nil : report.expectedFraction, tint: report.statusTint)
        Text(report.paceLine())
      }
    }
    .font(SerenityType.caption)
    .foregroundStyle(SerenityPalette.textSecondary)
  }

  private var actionColumn: some View {
    VStack(alignment: compactLayout ? .leading : .trailing, spacing: 6) {
      GoalStatusPill(text: report.statusLabel, tint: report.statusTint)
      HStack(spacing: 8) {
        primaryAction
      }
      if report.kind == .target, report.goal.status == .active, !report.needsSetup {
        Button(report.isPaused ? "Resume" : "Pause this week") {
          Task {
            if report.isPaused {
              await appState.resumeGoal(id: report.goal.id)
            } else {
              await appState.pauseGoalForWeek(id: report.goal.id)
            }
          }
        }
        .buttonStyle(.plain)
        .font(SerenityType.caption.weight(.medium))
        .foregroundStyle(SerenityPalette.accent)
        .hoverCursor(.pointingHand)
      }
    }
  }

  @ViewBuilder
  private var primaryAction: some View {
    if report.goal.status == .completed {
      EmptyView()
    } else if report.needsSetup {
      Button("Choose what counts", action: onEdit)
        .buttonStyle(SerenitySecondaryButtonStyle())
        .hoverCursor(.pointingHand)
    } else if report.kind == .area {
      Button("Log something") { logOpen.toggle() }
        .buttonStyle(SerenitySecondaryButtonStyle())
        .hoverCursor(.pointingHand)
    } else if report.logsByOne {
      Button("+1 \(report.unit.isEmpty ? "" : GoalReport.singular(report.unit))".trimmingCharacters(in: .whitespaces)) {
        Task { await appState.checkInGoal(id: report.goal.id, amount: 1, note: nil) }
      }
      .buttonStyle(SerenitySecondaryButtonStyle())
      .hoverCursor(.pointingHand)
    } else if report.isManual {
      Button {
        logOpen.toggle()
      } label: {
        Label("Log \(report.unit)", systemImage: "plus")
      }
      .buttonStyle(SerenitySecondaryButtonStyle())
      .hoverCursor(.pointingHand)
    }
  }

  @ViewBuilder
  private var detail: some View {
    VStack(alignment: .leading, spacing: 14) {
      if let why = report.goal.description, !why.isEmpty {
        Text("Why: \(why)")
          .font(SerenityType.body)
          .foregroundStyle(SerenityPalette.textSecondary)
      }

      if report.kind != .area, report.windowEnd != nil, report.series.count > 1 {
        GoalPaceChart(report: report)
          .frame(height: 160)
        if let caption = report.projectionCaption {
          Text(caption)
            .font(SerenityType.caption)
            .foregroundStyle(SerenityPalette.textSecondary)
        }
      }

      let checkIns = (report.goal.config.checkIns ?? []).sorted { $0.date > $1.date }.prefix(5)
      if !checkIns.isEmpty {
        VStack(alignment: .leading, spacing: 6) {
          Text(report.kind == .area ? "Logged" : "Check-ins")
            .font(SerenityType.caption)
            .foregroundStyle(SerenityPalette.textSecondary)
          ForEach(Array(checkIns)) { checkIn in
            HStack(spacing: 10) {
              Text(checkIn.date, format: .dateTime.day().month(.abbreviated))
                .font(SerenityType.caption)
                .foregroundStyle(SerenityPalette.textSecondary)
                .frame(width: 52, alignment: .leading)
              Text(checkInText(checkIn))
                .font(SerenityType.body)
              Spacer()
              Button {
                Task { await appState.removeGoalCheckIn(goalID: report.goal.id, checkInID: checkIn.id) }
              } label: {
                Image(systemName: "xmark")
                  .font(SerenityType.scaledSystem(size: 10, weight: .semibold))
                  .foregroundStyle(SerenityPalette.textSecondary)
              }
              .buttonStyle(.plain)
              .hoverCursor(.pointingHand)
              .accessibilityLabel("Remove check-in")
            }
          }
        }
      }

      HStack(spacing: 8) {
        Button("Edit", action: onEdit)
          .buttonStyle(SerenitySecondaryButtonStyle())
          .hoverCursor(.pointingHand)
        Button(report.goal.status == .paused ? "Resume goal" : "Pause goal") {
          Task { await appState.setGoalStatus(id: report.goal.id, status: report.goal.status == .paused ? .active : .paused) }
        }
        .buttonStyle(SerenitySecondaryButtonStyle())
        .hoverCursor(.pointingHand)
        if report.kind == .outcome {
          Button(report.goal.status == .completed ? "Reopen" : "Mark finished") {
            Task { await appState.setGoalStatus(id: report.goal.id, status: report.goal.status == .completed ? .active : .completed) }
          }
          .buttonStyle(SerenitySecondaryButtonStyle())
          .hoverCursor(.pointingHand)
        }
        Spacer()
        Button("Delete", role: .destructive) {
          Task { await appState.deleteGoal(id: report.goal.id) }
        }
        .buttonStyle(.borderless)
        .hoverCursor(.pointingHand)
      }
    }
  }

  private func checkInText(_ checkIn: GoalCheckIn) -> String {
    let amount = report.kind == .area ? nil : "+\(report.amountPhrase(checkIn.amount))"
    return [amount, checkIn.note.map { "“\($0)”" }].compactMap { $0 }.joined(separator: "  ")
  }
}

/// Logging right where the goal is: one-tap amounts, any other amount, and an optional note.
/// Areas take a note only, since touching the area is what counts.
private struct GoalLogPanel: View {
  @EnvironmentObject private var appState: AppState

  let report: GoalReport
  let onDone: () -> Void

  @State private var amountText = ""
  @State private var note = ""

  private var amount: Double? {
    Double(amountText.replacingOccurrences(of: ",", with: ".")).flatMap { $0 > 0 ? $0 : nil }
  }

  var body: some View {
    HStack(spacing: 8) {
      if report.kind == .area {
        TextField("What did you do?", text: $note)
          .textFieldStyle(.plain)
          .serenityInputField()
          .onSubmit(logArea)
        Button("Log", action: logArea)
          .buttonStyle(SerenityPrimaryButtonStyle())
          .disabled(note.trimmingCharacters(in: .whitespaces).isEmpty)
      } else {
        Text("Add")
          .font(SerenityType.caption)
          .foregroundStyle(SerenityPalette.textSecondary)
        ForEach(report.logPresets, id: \.self) { preset in
          Button("+\(report.amountPhrase(preset))") { log(preset) }
            .buttonStyle(SerenitySecondaryButtonStyle())
            .hoverCursor(.pointingHand)
        }
        TextField(report.unit.isEmpty ? "Other" : "Other (\(report.unit))", text: $amountText)
          .textFieldStyle(.plain)
          .serenityInputField()
          .frame(width: 120)
          .onSubmit { if let amount { log(amount) } }
        TextField("Note (optional)", text: $note)
          .textFieldStyle(.plain)
          .serenityInputField()
        Button("Add") { if let amount { log(amount) } }
          .buttonStyle(SerenityPrimaryButtonStyle())
          .disabled(amount == nil)
      }
    }
    .padding(10)
    .background(SerenityPalette.panelBackground.opacity(0.6), in: RoundedRectangle(cornerRadius: 10, style: .continuous))
    .overlay(RoundedRectangle(cornerRadius: 10, style: .continuous).stroke(SerenityPalette.thinBorder, lineWidth: 1))
  }

  private func log(_ value: Double) {
    let noteText = note
    Task { await appState.checkInGoal(id: report.goal.id, amount: value, note: noteText) }
    onDone()
  }

  private func logArea() {
    let noteText = note.trimmingCharacters(in: .whitespaces)
    guard !noteText.isEmpty else { return }
    Task { await appState.checkInGoal(id: report.goal.id, amount: 1, note: noteText) }
    onDone()
  }
}

struct GoalPaceBar: View {
  let fraction: Double
  let expected: Double?
  let tint: Color

  var body: some View {
    GeometryReader { proxy in
      ZStack(alignment: .leading) {
        Capsule()
          .fill(SerenityPalette.border)
          .frame(height: 6)
        Capsule()
          .fill(tint)
          .frame(width: max(proxy.size.width * fraction, fraction > 0 ? 6 : 0), height: 6)
        if let expected {
          RoundedRectangle(cornerRadius: 1)
            .fill(SerenityPalette.textPrimary)
            .frame(width: 2, height: 12)
            .offset(x: min(max(proxy.size.width * expected - 1, 0), proxy.size.width - 2))
        }
      }
      .frame(maxHeight: .infinity)
    }
    .frame(height: 12)
    .accessibilityElement(children: .ignore)
    .accessibilityLabel("\(Int((fraction * 100).rounded())) percent done")
  }
}

private struct GoalPaceChart: View {
  let report: GoalReport

  var body: some View {
    Chart {
      if let start = report.windowStart, let end = report.windowEnd {
        LineMark(x: .value("Date", start), y: .value("Expected", 0), series: .value("Line", "Pace"))
          .foregroundStyle(SerenityPalette.textSecondary)
          .lineStyle(StrokeStyle(lineWidth: 1.5, dash: [4, 5]))
        LineMark(x: .value("Date", end), y: .value("Expected", report.target), series: .value("Line", "Pace"))
          .foregroundStyle(SerenityPalette.textSecondary)
          .lineStyle(StrokeStyle(lineWidth: 1.5, dash: [4, 5]))
      }
      ForEach(Array(report.series.enumerated()), id: \.offset) { _, point in
        LineMark(x: .value("Date", point.date), y: .value("Done", point.value), series: .value("Line", "Done"))
          .foregroundStyle(report.statusTint)
          .lineStyle(StrokeStyle(lineWidth: 2.5))
          .interpolationMethod(.stepEnd)
      }
      RuleMark(x: .value("Today", Date()))
        .foregroundStyle(SerenityPalette.textSecondary.opacity(0.5))
    }
    .chartYScale(domain: 0...max(report.target, report.current, 1))
    .chartXAxis {
      AxisMarks(values: .automatic(desiredCount: 4)) { _ in
        AxisGridLine().foregroundStyle(SerenityPalette.thinBorder)
        AxisValueLabel(format: .dateTime.day().month(.abbreviated))
      }
    }
    .chartYAxis {
      AxisMarks(position: .leading, values: .automatic(desiredCount: 3)) { _ in
        AxisGridLine().foregroundStyle(SerenityPalette.thinBorder)
        AxisValueLabel()
      }
    }
    .accessibilityLabel("Pace chart: \(report.progressLabel), \(report.statusLabel)")
  }
}

extension GoalReport {
  var statusTint: Color {
    if goal.status == .completed { return SerenityPalette.routineAccent }
    if isPaused || needsSetup { return SerenityPalette.textSecondary }
    if needsAttention { return SerenityPalette.attention }
    if case .done = pace { return SerenityPalette.routineAccent }
    return SerenityPalette.accent
  }

  var metaLine: String {
    switch kind {
    case .area:
      var parts: [String] = []
      if let tag = goal.config.areaTag { parts.append("#\(tag)") }
      parts.append("goes quiet after \(quietThreshold) days")
      return parts.joined(separator: " · ")
    case .target:
      let period = goal.config.timeframe == .monthly ? "this month" : (goal.config.timeframe == .daily ? "today" : "this week")
      return "\(progressLabel) \(period) · \(source.title)"
    case .outcome:
      var parts = [progressLabel]
      if let due = windowEnd {
        let days = Calendar.current.dateComponents([.day], from: Calendar.current.startOfDay(for: Date()), to: Calendar.current.startOfDay(for: due)).day ?? 0
        parts.append("due \(due.formatted(.dateTime.day().month(.abbreviated)))" + (days >= 0 ? " · \(days) days left" : " · \(-days) days over"))
      }
      parts.append(source.title)
      return parts.joined(separator: " · ")
    }
  }

  var projectionCaption: String? {
    guard let projected, case .behind = pace else { return nil }
    return "At this rate you land on about \(GoalReport.format(projected.rounded())) of \(GoalReport.format(target))."
  }
}

extension GoalKind {
  var groupTitle: String {
    switch self {
    case .outcome:
      return "Finish by a date"
    case .target:
      return "Every week or month"
    case .area:
      return "Keep alive"
    }
  }

  var groupNote: String {
    switch self {
    case .outcome:
      return "One finish line. Behind means the date is at risk."
    case .target:
      return "Starts fresh each period. Pause a week and it won't count against you."
    case .area:
      return "No number. Serenity flags an area when nothing has touched it for a while."
    }
  }

  var choiceTitle: String {
    switch self {
    case .outcome:
      return "Finish by a date"
    case .target:
      return "Number per period"
    case .area:
      return "Keep an area alive"
    }
  }
}

extension GoalSource {
  var title: String {
    switch self {
    case .manual:
      return "check-ins"
    case .projectTasks:
      return "tasks in a project"
    case .completedTasks:
      return "any finished task"
    case .routine:
      return "routine days"
    case .journalEntries:
      return "journal entries"
    case .focusTime:
      return "focus time"
    }
  }
}

/// New goals start from what you're aiming for, then what moves it; the source is suggested from the
/// name, hand-logged goals need a unit, and a preview says how the goal will read once saved.
struct GoalEditorSheet: View {
  @Environment(\.dismiss) private var dismiss

  let goal: GoalEntity?
  let projects: [ProjectEntity]
  let routines: [RoutineEntity]
  let onSave: (GoalDraft) -> Void

  @State private var draft: GoalDraft
  @State private var targetText: String
  @State private var step: Int
  /// Until the person picks a source, it follows the name as they type.
  @State private var sourceChosen: Bool

  init(goal: GoalEntity?, projects: [ProjectEntity], routines: [RoutineEntity], onSave: @escaping (GoalDraft) -> Void) {
    self.goal = goal
    self.projects = projects
    self.routines = routines
    self.onSave = onSave
    var draft = goal.map(GoalDraft.init(goal:)) ?? GoalDraft()
    if goal == nil { draft.target = 0 }
    _draft = State(initialValue: draft)
    let usesProjectCount = goal != nil && draft.source == .projectTasks && goal?.config.targetCount == nil
    _targetText = State(initialValue: goal == nil || usesProjectCount ? "" : GoalReport.format(draft.target))
    _step = State(initialValue: goal == nil ? 1 : 2)
    _sourceChosen = State(initialValue: goal != nil)
  }

  private var targetValue: Double? {
    Double(targetText.replacingOccurrences(of: ",", with: "."))
  }

  private var projectName: String? {
    draft.projectId.flatMap { id in projects.first { $0.id == id }?.name }
  }

  private var routineName: String? {
    draft.routineId.flatMap { id in routines.first { $0.id == id }?.title }
  }

  private var suggested: GoalSource {
    draft.suggestedSource(routines: routines, projects: projects)
  }

  private var canSave: Bool {
    guard !draft.title.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else { return false }
    switch draft.kind {
    case .area:
      return draft.projectId != nil || !draft.areaTag.trimmingCharacters(in: .whitespaces).isEmpty
    case .outcome, .target:
      if draft.needsUnit { return false }
      if draft.source == .projectTasks && draft.projectId == nil { return false }
      if draft.source == .routine && draft.routineId == nil { return false }
      if draft.kind == .outcome && draft.source == .projectTasks && targetText.isEmpty { return true }
      return (targetValue ?? 0) > 0
    }
  }

  var body: some View {
    VStack(spacing: 0) {
      HStack(alignment: .center, spacing: 12) {
        VStack(alignment: .leading, spacing: 2) {
          Text(goal == nil ? "New goal · step \(step) of 2" : "Edit goal")
            .font(SerenityType.scaledSystem(size: 11, weight: .semibold))
            .tracking(0.9)
            .textCase(.uppercase)
            .foregroundStyle(SerenityPalette.textSecondary)
          Text(step == 1 ? "What are you aiming for?" : (draft.kind == .area ? "What keeps it alive?" : "What counts toward it?"))
            .font(SerenityType.sectionTitle)
        }
        Spacer()
      }
      .padding(20)

      Divider().overlay(SerenityPalette.thinBorder)

      ScrollView {
        VStack(alignment: .leading, spacing: 18) {
          if step == 1 {
            shapeChoices
          } else {
            details
          }
        }
        .padding(20)
        .frame(maxWidth: .infinity, alignment: .leading)
      }

      Divider().overlay(SerenityPalette.thinBorder)

      HStack(spacing: 10) {
        if step == 2 {
          Button(goal == nil ? "Back" : "Change kind") { step = 1 }
            .buttonStyle(SerenitySecondaryButtonStyle())
        }
        Spacer()
        Button("Cancel") { dismiss() }
          .buttonStyle(SerenitySecondaryButtonStyle())
          .keyboardShortcut(.cancelAction)
        if step == 2 {
          Button(goal == nil ? "Create goal" : "Save") {
            var saved = draft
            saved.target = targetValue ?? 0
            onSave(saved)
            dismiss()
          }
          .buttonStyle(SerenityPrimaryButtonStyle())
          .disabled(!canSave)
          .keyboardShortcut(.defaultAction)
        }
      }
      .padding(16)
    }
    .frame(minWidth: 560, idealWidth: 620, minHeight: 600, idealHeight: 680)
    .onChange(of: draft.title) { _, _ in
      guard !sourceChosen, draft.kind != .area else { return }
      choose(suggested, byHand: false)
    }
  }

  private var shapeChoices: some View {
    VStack(alignment: .leading, spacing: 12) {
      Text("Pick the one that sounds like your goal. You can change it later.")
        .font(SerenityType.body)
        .foregroundStyle(SerenityPalette.textSecondary)
      shapeButton(.outcome, icon: "flag", title: "Finish something by a date", example: "Ship the app by 15 Dec · Move into the new flat by January")
      shapeButton(.target, icon: "arrow.triangle.2.circlepath", title: "Do something regularly", example: "Run 60 km a month · Journal 5 days a week · 15 h of deep work a week")
      shapeButton(.area, icon: "heart", title: "Keep an area of life alive", example: "Health · Friends · Home. No number; Serenity tells you when it goes quiet.")
    }
  }

  private func shapeButton(_ kind: GoalKind, icon: String, title: String, example: String) -> some View {
    Button {
      draft.kind = kind
      if !sourceChosen || (kind != .area && draft.source == .manual && draft.unit.isEmpty) {
        choose(draft.suggestedSource(routines: routines, projects: projects), byHand: false)
      }
      step = 2
    } label: {
      HStack(alignment: .top, spacing: 14) {
        Image(systemName: icon)
          .font(SerenityType.scaledSystem(size: 15, weight: .semibold))
          .foregroundStyle(SerenityPalette.accent)
          .frame(width: 36, height: 36)
          .background(SerenityPalette.accent.opacity(0.12), in: RoundedRectangle(cornerRadius: 10, style: .continuous))
        VStack(alignment: .leading, spacing: 3) {
          Text(title)
            .font(SerenityType.bodyLarge.weight(.semibold))
            .foregroundStyle(SerenityPalette.textPrimary)
          Text(example)
            .font(SerenityType.body)
            .foregroundStyle(SerenityPalette.textSecondary)
            .multilineTextAlignment(.leading)
        }
        Spacer(minLength: 0)
        if goal != nil && draft.kind == kind {
          Image(systemName: "checkmark")
            .foregroundStyle(SerenityPalette.accent)
        }
      }
      .padding(16)
      .frame(maxWidth: .infinity, alignment: .leading)
      .background(SerenityPalette.panelBackground, in: RoundedRectangle(cornerRadius: 12, style: .continuous))
      .overlay(RoundedRectangle(cornerRadius: 12, style: .continuous).stroke(SerenityPalette.border, lineWidth: 1))
      .contentShape(Rectangle())
    }
    .buttonStyle(.plain)
    .hoverCursor(.pointingHand)
  }

  @ViewBuilder
  private var details: some View {
    field("Name") {
      TextField(placeholder, text: $draft.title)
        .textFieldStyle(.plain)
        .serenityInputField()
    }

    switch draft.kind {
    case .target:
      field("How often") {
        Picker("How often", selection: $draft.timeframe) {
          Text("Every week").tag(GoalTimeframe.weekly)
          Text("Every month").tag(GoalTimeframe.monthly)
        }
        .labelsHidden()
        .pickerStyle(.segmented)
        .frame(maxWidth: 280)
      }
      sourceOptions
      targetFields
    case .outcome:
      field("Finish by") {
        DatePicker("Finish by", selection: $draft.dueDate, displayedComponents: .date)
          .labelsHidden()
          .frame(maxWidth: 200, alignment: .leading)
      }
      sourceOptions
      targetFields
    case .area:
      HStack(alignment: .top, spacing: 12) {
        field("Tag that touches it") {
          TextField("health", text: $draft.areaTag)
            .textFieldStyle(.plain)
            .serenityInputField()
        }
        field("Or a project (optional)") {
          projectPicker
        }
      }
      Stepper("Flag it after \(draft.quietDays) quiet days", value: $draft.quietDays, in: 2...60)
        .font(SerenityType.body)
    }

    field("Why it matters (optional)") {
      TextField("A daily driver I would pay for", text: $draft.why)
        .textFieldStyle(.plain)
        .serenityInputField()
    }

    preview
  }

  private var placeholder: String {
    switch draft.kind {
    case .outcome: return "Ship Serenity 1.0"
    case .target: return "Run 60 km a month"
    case .area: return "Health"
    }
  }

  private var sourceChoices: [(GoalSource, String, String)] {
    let log = (GoalSource.manual, draft.kind == .outcome ? "A number you log yourself" : "Something you log yourself", "Kilometres, pages, money. A Log button sits on the goal and the Today card.")
    let project = (GoalSource.projectTasks, "Tasks in a project", draft.kind == .outcome ? "Each finished task counts. Leave the target blank to finish when the project does." : "Each task you finish in one project counts.")
    let any = (GoalSource.completedTasks, "Any task you finish", "Every completed task counts.")
    let routine = (GoalSource.routine, "Days you tick a routine", "Counts the days you tick it. Nothing extra to log.")
    let focus = (GoalSource.focusTime, "Focus time", "Hours from finished focus sessions.")
    let journal = (GoalSource.journalEntries, "Journal entries", "Each entry counts once.")
    return draft.kind == .outcome
      ? [project, log, any, focus, journal, routine]
      : [log, routine, project, any, focus, journal]
  }

  private var sourceOptions: some View {
    VStack(alignment: .leading, spacing: 8) {
      Text("What moves it forward?")
        .font(SerenityType.caption)
        .foregroundStyle(SerenityPalette.textSecondary)
      ForEach(sourceChoices, id: \.0) { option in
        let selected = draft.source == option.0
        Button {
          choose(option.0, byHand: true)
        } label: {
          HStack(alignment: .top, spacing: 12) {
            Image(systemName: selected ? "largecircle.fill.circle" : "circle")
              .foregroundStyle(selected ? SerenityPalette.accent : SerenityPalette.textSecondary)
              .padding(.top, 2)
            VStack(alignment: .leading, spacing: 2) {
              HStack(spacing: 8) {
                Text(option.1)
                  .font(SerenityType.bodyMedium)
                  .foregroundStyle(SerenityPalette.textPrimary)
                if option.0 == suggested {
                  GoalStatusPill(text: "Suggested", tint: SerenityPalette.accent)
                }
              }
              Text(option.2)
                .font(SerenityType.caption)
                .foregroundStyle(SerenityPalette.textSecondary)
                .multilineTextAlignment(.leading)
            }
            Spacer(minLength: 0)
          }
          .padding(12)
          .frame(maxWidth: .infinity, alignment: .leading)
          .background(selected ? SerenityPalette.accent.opacity(0.10) : SerenityPalette.panelBackground, in: RoundedRectangle(cornerRadius: 10, style: .continuous))
          .overlay(RoundedRectangle(cornerRadius: 10, style: .continuous).stroke(selected ? SerenityPalette.accent.opacity(0.45) : SerenityPalette.border, lineWidth: 1))
          .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .hoverCursor(.pointingHand)
        .accessibilityAddTraits(selected ? .isSelected : [])
      }

      if draft.source == .projectTasks {
        field("Project") { projectPicker }
      }
      if draft.source == .routine {
        field("Routine") {
          Picker("Routine", selection: $draft.routineId) {
            Text("Choose a routine").tag(String?.none)
            ForEach(routines) { routine in
              Text(routine.title).tag(Optional(routine.id))
            }
          }
          .labelsHidden()
          .frame(maxWidth: 320, alignment: .leading)
        }
      }
    }
  }

  private var targetFields: some View {
    VStack(alignment: .leading, spacing: 6) {
      HStack(alignment: .bottom, spacing: 12) {
        field(draft.kind == .target ? "How much each \(draft.timeframe == .monthly ? "month" : "week")" : "Target") {
          TextField(draft.source == .projectTasks && draft.kind == .outcome ? "All tasks" : "60", text: $targetText)
            .textFieldStyle(.plain)
            .serenityInputField()
            .frame(width: 140)
        }
        if draft.source == .manual {
          field("Unit") {
            TextField("km, pages, $", text: $draft.unit)
              .textFieldStyle(.plain)
              .serenityInputField()
              .frame(width: 180)
          }
        } else {
          Text(draft.effectiveUnit)
            .font(SerenityType.body)
            .foregroundStyle(SerenityPalette.textSecondary)
            .padding(.bottom, 9)
        }
      }
      if draft.needsUnit {
        Text("Add a unit so the number means something, like km or pages.")
          .font(SerenityType.caption)
          .foregroundStyle(SerenityPalette.attention)
      }
    }
  }

  private var projectPicker: some View {
    Picker("Project", selection: $draft.projectId) {
      Text("Choose a project").tag(String?.none)
      ForEach(projects) { project in
        Text(project.name).tag(Optional(project.id))
      }
    }
    .labelsHidden()
    .frame(maxWidth: 320, alignment: .leading)
  }

  private var preview: some View {
    VStack(alignment: .leading, spacing: 10) {
      Text("How it will read")
        .font(SerenityType.scaledSystem(size: 11, weight: .semibold))
        .tracking(0.9)
        .textCase(.uppercase)
        .foregroundStyle(SerenityPalette.textSecondary)
      Text(draft.previewSentence(projectName: projectName, routineName: routineName, targetText: targetText))
        .font(SerenityType.body)
        .foregroundStyle(SerenityPalette.textPrimary)
        .fixedSize(horizontal: false, vertical: true)
      if draft.kind == .target, !draft.needsUnit, let target = targetValue, target > 0 {
        let elapsed = periodElapsed
        GoalPaceBar(fraction: 0, expected: elapsed, tint: SerenityPalette.accent)
        Text("Today an even pace puts you at about \(GoalReport.format((target * elapsed).rounded())) \(draft.effectiveUnit). That's the short line on the bar.")
          .font(SerenityType.caption)
          .foregroundStyle(SerenityPalette.textSecondary)
      } else if draft.kind == .outcome, !draft.needsUnit {
        Text("Serenity spreads it evenly to \(draft.dueDate.formatted(.dateTime.day().month(.abbreviated))) and shows how far ahead or behind you are.")
          .font(SerenityType.caption)
          .foregroundStyle(SerenityPalette.textSecondary)
      }
    }
    .padding(14)
    .frame(maxWidth: .infinity, alignment: .leading)
    .background(SerenityPalette.panelBackground, in: RoundedRectangle(cornerRadius: 12, style: .continuous))
    .overlay(RoundedRectangle(cornerRadius: 12, style: .continuous).stroke(SerenityPalette.thinBorder, lineWidth: 1))
  }

  /// How far through this week or month today is, for the preview's pace line.
  private var periodElapsed: Double {
    let now = Date()
    let component: Calendar.Component = draft.timeframe == .monthly ? .month : .weekOfYear
    guard let period = Calendar.current.dateInterval(of: component, for: now), period.duration > 0 else { return 0 }
    return min(max(now.timeIntervalSince(period.start) / period.duration, 0), 1)
  }

  private func choose(_ source: GoalSource, byHand: Bool) {
    draft.source = source
    if byHand { sourceChosen = true }
    if source == .routine, draft.routineId == nil {
      draft.routineId = draft.matchingRoutine(in: routines)?.id
    }
  }

  private func field<Content: View>(_ label: String, @ViewBuilder content: () -> Content) -> some View {
    VStack(alignment: .leading, spacing: 7) {
      Text(label)
        .font(SerenityType.caption)
        .foregroundStyle(SerenityPalette.textSecondary)
      content()
    }
  }
}

private struct ProjectsSectionView: View {
  @EnvironmentObject private var appState: AppState

  @State private var newProjectName = ""
  @State private var newProjectDescription = ""
  @State private var newProjectColor: Color = ProjectColorCodec.fallbackColor
  @State private var editingProject: ProjectEntity?

  var body: some View {
    VStack(alignment: .leading, spacing: 16) {
      GroupBox("New Project") {
        VStack(alignment: .leading, spacing: 10) {
          TextField("Project name", text: $newProjectName)
            .textFieldStyle(.plain)
            .serenityInputField()
          TextField("Description", text: $newProjectDescription)
            .textFieldStyle(.plain)
            .serenityInputField()
          HStack(spacing: 10) {
            ColorPicker("Project color", selection: $newProjectColor, supportsOpacity: false)
            Text(ProjectColorCodec.hex(from: newProjectColor))
              .font(SerenityType.scaledSystem(size: 11, weight: .regular, design: .monospaced))
              .foregroundStyle(.secondary)
          }

          HStack {
            Button("Create Project") {
              let name = newProjectName
              let description = newProjectDescription
              let colorHex = ProjectColorCodec.hex(from: newProjectColor)

              Task {
                await appState.createProject(
                  name: name,
                  description: description,
                  color: colorHex
                )
              }

              newProjectName = ""
              newProjectDescription = ""
              newProjectColor = ProjectColorCodec.fallbackColor
            }
            .buttonStyle(SerenityPrimaryButtonStyle())
          .hoverCursor(.pointingHand)

            Toggle("Include archived", isOn: $appState.includeArchivedProjects)
              .onChange(of: appState.includeArchivedProjects) { _, _ in
                Task {
                  await appState.refreshCoreWorkflowData()
                }
              }
          }
        }
        .padding(.top, 8)
      }

      GroupBox("Projects") {
        VStack(alignment: .leading, spacing: 10) {
          if appState.projects.isEmpty {
            Text("No projects available")
              .foregroundStyle(.secondary)
          } else {
            ForEach(appState.projects) { project in
              VStack(alignment: .leading, spacing: 8) {
                HStack {
                  VStack(alignment: .leading, spacing: 3) {
                    Text(project.name)
                      .font(SerenityType.bodyLarge.weight(.semibold))
                    Text(project.description ?? "No description")
                      .font(SerenityType.caption)
                      .foregroundStyle(.secondary)
                    HStack(spacing: 6) {
                      Circle()
                        .fill(ProjectColorCodec.color(from: project.color) ?? Color.secondary)
                        .frame(width: 10, height: 10)
                      Text("Color: \(project.color)")
                        .font(SerenityType.scaledSystem(size: 10, weight: .regular))
                        .foregroundStyle(.secondary)
                    }
                  }

                  Spacer()

                  if project.archived {
                    Text("Archived")
                      .font(SerenityType.caption)
                      .padding(.horizontal, 8)
                      .padding(.vertical, 2)
                      .background(Color.secondary.opacity(0.2), in: Capsule())
                  }
                }

                HStack {
                  Button(project.archived ? "Unarchive" : "Archive") {
                    Task {
                      await appState.toggleProjectArchive(id: project.id)
                    }
                  }
                  .buttonStyle(.bordered)
          .hoverCursor(.pointingHand)

                  Button("Edit") {
                    editingProject = project
                  }
                  .buttonStyle(.bordered)
          .hoverCursor(.pointingHand)

                  Spacer()

                  Button("Delete", role: .destructive) {
                    Task {
                      await appState.deleteProject(id: project.id)
                    }
                  }
                  .buttonStyle(.borderless)
          .hoverCursor(.pointingHand)
                }
              }
              .padding(10)
              .background(SerenityPalette.innerCardBackground, in: RoundedRectangle(cornerRadius: 10))
            }
          }
        }
        .padding(.top, 8)
      }
    }
    .sheet(item: $editingProject) { project in
      ProjectEditorView(project: project) { name, description, color in
        Task {
          await appState.updateProject(id: project.id, name: name, description: description, color: color)
        }
      }
      .serenityDesktopSheetSize(minWidth: 420, minHeight: 260)
    }
  }
}

struct AIProviderDropdownAvailability {
  static func enabledProviders(from credentials: [AICredentialEntity]) -> [AICredentialProvider] {
    var providers: [AICredentialProvider] = []

    for credential in credentials where credential.enabled && !providers.contains(credential.provider) {
      providers.append(credential.provider)
    }

    return providers
  }
}

private struct CostCenterSectionView: View {
  @EnvironmentObject private var appState: AppState
  @Environment(\.serenityCompactLayout) private var compactLayout

  @State private var selectedWindow: CostWindow = .thirtyDays
  @State private var rateProvider: AIUsageProvider = .openai
  @State private var rateModel = ""
  @State private var inputRate = 0.0
  @State private var outputRate = 0.0
  @State private var refreshingLiteLLM = false

  private enum CostWindow: String, CaseIterable, Identifiable {
    case sevenDays = "Last 7 days"
    case fourteenDays = "Last 14 days"
    case thirtyDays = "Last 30 days"
    case all = "All time"

    var id: String { rawValue }

    var cutoffDate: Date? {
      switch self {
      case .sevenDays:
        Calendar.current.date(byAdding: .day, value: -7, to: Date())
      case .fourteenDays:
        Calendar.current.date(byAdding: .day, value: -14, to: Date())
      case .thirtyDays:
        Calendar.current.date(byAdding: .day, value: -30, to: Date())
      case .all:
        nil
      }
    }
  }

  private struct BreakdownRow: Identifiable {
    let id: String
    let label: String
    let calls: Int
    let tokens: Int
    let cost: Double
  }

  private var filteredUsage: [AIUsageEntity] {
    guard let cutoff = selectedWindow.cutoffDate else {
      return appState.aiUsageEntries
    }
    return appState.aiUsageEntries.filter { $0.timestamp >= cutoff }
  }

  private var sortedRates: [AIModelRateEntity] {
    appState.aiModelRates.sorted {
      if $0.provider == $1.provider {
        return $0.model.localizedCaseInsensitiveCompare($1.model) == .orderedAscending
      }
      return $0.provider.rawValue < $1.provider.rawValue
    }
  }

  private var totalTokens: Int {
    filteredUsage.reduce(0) { $0 + $1.totalTokens }
  }

  private var totalCost: Double {
    filteredUsage.reduce(0) { $0 + ($1.totalCostUSD ?? 0) }
  }

  private var missingRateRows: [AIUsageEntity] {
    filteredUsage.filter { $0.totalTokens > 0 && $0.totalCostUSD == nil }
  }

  private var providerBreakdown: [BreakdownRow] {
    groupedBreakdown { providerTitle($0.provider) }
  }

  private var operationBreakdown: [BreakdownRow] {
    groupedBreakdown { $0.operation.label }
  }

  private var modelBreakdown: [BreakdownRow] {
    groupedBreakdown { normalizedModel($0.model) }
  }

  var body: some View {
    VStack(alignment: .leading, spacing: 18) {
      controlsRow
      summaryCards
      spendPanels
      modelBreakdownPanel
      recentUsagePanel
      missingRatesPanel
      rateEditorPanel
    }
    .task {
      await appState.refreshAIWorkflows()
    }
  }

  private var controlsRow: some View {
    HStack(alignment: .center, spacing: 12) {
      ScrollView(.horizontal, showsIndicators: false) {
        HStack(spacing: 8) {
          ForEach(CostWindow.allCases) { window in
            Button {
              selectedWindow = window
            } label: {
              Text(window.rawValue)
                .font(SerenityType.caption.weight(.medium))
                .padding(.horizontal, 10)
                .padding(.vertical, 6)
                .foregroundStyle(selectedWindow == window ? SerenityPalette.textOnInteractiveSurface : SerenityPalette.textSecondary)
                .background(
                  Capsule()
                    .fill(selectedWindow == window ? SerenityPalette.activeItemBackground : SerenityPalette.panelBackgroundRaised)
                )
            }
            .buttonStyle(.plain)
            .hoverCursor(.pointingHand)
          }
        }
      }

      Spacer()

      Button {
        Task { await appState.refreshAIWorkflows() }
      } label: {
        Label("Refresh", systemImage: "arrow.clockwise")
      }
      .buttonStyle(SerenitySecondaryButtonStyle())
      .hoverCursor(.pointingHand)
    }
  }

  private var summaryCards: some View {
    ViewThatFits(in: .horizontal) {
      HStack(spacing: 12) {
        metricCard(title: "Total Tokens", value: formatTokens(totalTokens), icon: "number", tint: .blue)
        metricCard(title: "Estimated Cost", value: formatUSD(totalCost), icon: "dollarsign.circle.fill", tint: .green)
        metricCard(title: "API Calls", value: "\(filteredUsage.count)", icon: "waveform.path.ecg", tint: .orange)
        metricCard(title: "Missing Rates", value: "\(missingRateKeys.count)", icon: "exclamationmark.triangle.fill", tint: missingRateKeys.isEmpty ? SerenityPalette.textSecondary : .orange)
      }

      LazyVGrid(columns: [GridItem(.flexible()), GridItem(.flexible())], spacing: 12) {
        metricCard(title: "Total Tokens", value: formatTokens(totalTokens), icon: "number", tint: .blue)
        metricCard(title: "Estimated Cost", value: formatUSD(totalCost), icon: "dollarsign.circle.fill", tint: .green)
        metricCard(title: "API Calls", value: "\(filteredUsage.count)", icon: "waveform.path.ecg", tint: .orange)
        metricCard(title: "Missing Rates", value: "\(missingRateKeys.count)", icon: "exclamationmark.triangle.fill", tint: missingRateKeys.isEmpty ? SerenityPalette.textSecondary : .orange)
      }
    }
  }

  private func metricCard(title: String, value: String, icon: String, tint: Color) -> some View {
    VStack(alignment: .leading, spacing: 8) {
      Image(systemName: icon)
        .font(SerenityType.scaledSystem(size: 18, weight: .semibold))
        .foregroundStyle(tint)
      Text(value)
        .font(SerenityType.scaledSystem(size: 20, weight: .semibold))
        .lineLimit(1)
        .minimumScaleFactor(0.8)
      Text(title)
        .font(SerenityType.caption)
        .foregroundStyle(SerenityPalette.textSecondary)
    }
    .padding(14)
    .frame(maxWidth: .infinity, minHeight: 104, alignment: .leading)
    .background(SerenityPalette.panelBackground, in: RoundedRectangle(cornerRadius: 14, style: .continuous))
    .overlay(
      RoundedRectangle(cornerRadius: 14, style: .continuous)
        .stroke(SerenityPalette.border, lineWidth: 1)
    )
  }

  private var spendPanels: some View {
    ViewThatFits(in: .horizontal) {
      HStack(alignment: .top, spacing: 12) {
        chartPanel(title: "Spend by Provider", rows: providerBreakdown, chart: .bar)
        chartPanel(title: "Spend by Operation", rows: operationBreakdown, chart: .sector)
      }
      VStack(spacing: 12) {
        chartPanel(title: "Spend by Provider", rows: providerBreakdown, chart: .bar)
        chartPanel(title: "Spend by Operation", rows: operationBreakdown, chart: .sector)
      }
    }
  }

  private enum ChartKind {
    case bar
    case sector
  }

  private func chartPanel(title: String, rows: [BreakdownRow], chart: ChartKind) -> some View {
    VStack(alignment: .leading, spacing: 12) {
      Text(title)
        .font(SerenityType.sectionTitle)

      if rows.isEmpty {
        emptyPanelText("No usage in \(selectedWindow.rawValue.lowercased()).")
          .frame(maxWidth: .infinity, minHeight: 180)
      } else if chart == .bar {
        Chart(rows) { row in
          BarMark(
            x: .value("Category", row.label),
            y: .value("Cost", row.cost)
          )
          .cornerRadius(5)
          .foregroundStyle(by: .value("Category", row.label))
        }
        .chartForegroundStyleScale(domain: rows.map(\.label), range: chartPalette(count: rows.count))
        .chartYAxis {
          AxisMarks(position: .leading)
        }
        .frame(height: 180)
      } else {
        let palette = chartPalette(count: rows.count)

        Chart(rows) { row in
          SectorMark(
            angle: .value("Cost", row.cost),
            innerRadius: .ratio(0.55),
            angularInset: 2
          )
          .foregroundStyle(by: .value("Operation", row.label))
        }
        .chartForegroundStyleScale(domain: rows.map(\.label), range: palette)
        .chartLegend(position: .bottom, alignment: .center, spacing: 8)
        .chartLegend(compactLayout ? .hidden : .visible)
        .frame(height: 180)

        // The built-in legend names the slices but not their size, which is the
        // one thing worth reading on a phone-width donut.
        if compactLayout {
          VStack(alignment: .leading, spacing: 8) {
            ForEach(Array(rows.enumerated()), id: \.element.id) { index, row in
              HStack(spacing: 8) {
                RoundedRectangle(cornerRadius: 3, style: .continuous)
                  .fill(palette[index % max(palette.count, 1)])
                  .frame(width: 10, height: 10)

                Text(row.label)
                  .font(SerenityType.body)

                Spacer(minLength: 8)

                Text(formatUSD(row.cost))
                  .font(SerenityType.bodyMedium)
                  .foregroundStyle(SerenityPalette.textSecondary)
              }
            }
          }
        }
      }
    }
    .padding(16)
    .frame(maxWidth: .infinity, alignment: .topLeading)
    .background(SerenityPalette.panelBackground, in: RoundedRectangle(cornerRadius: 14, style: .continuous))
    .overlay(
      RoundedRectangle(cornerRadius: 14, style: .continuous)
        .stroke(SerenityPalette.border, lineWidth: 1)
    )
  }

  private var modelBreakdownPanel: some View {
    tablePanel(title: "Breakdown by Model") {
      VStack(alignment: .leading, spacing: 8) {
        modelHeader
        Divider().overlay(SerenityPalette.thinBorder)
        if modelBreakdown.isEmpty {
          emptyPanelText("No model usage in \(selectedWindow.rawValue.lowercased()).")
            .padding(.vertical, 12)
        } else {
          ForEach(modelBreakdown.prefix(12)) { row in
            HStack(spacing: 10) {
              Text(row.label)
                .font(SerenityType.caption)
                .lineLimit(1)
                .truncationMode(.middle)
                .frame(maxWidth: .infinity, alignment: .leading)
              Text("\(row.calls)")
                .font(SerenityType.caption)
                .frame(width: 64, alignment: .trailing)
              Text(formatTokens(row.tokens))
                .font(SerenityType.caption)
                .frame(width: 96, alignment: .trailing)
              Text(formatUSD(row.cost))
                .font(SerenityType.caption)
                .frame(width: 108, alignment: .trailing)
            }
            Divider().overlay(SerenityPalette.thinBorder)
          }
        }
      }
    }
  }

  private var modelHeader: some View {
    HStack(spacing: 10) {
      Text("Model").frame(maxWidth: .infinity, alignment: .leading)
      Text("Calls").frame(width: 64, alignment: .trailing)
      Text("Tokens").frame(width: 96, alignment: .trailing)
      Text("Cost").frame(width: 108, alignment: .trailing)
    }
    .font(SerenityType.caption.weight(.semibold))
    .foregroundStyle(SerenityPalette.textSecondary)
  }

  private var recentUsagePanel: some View {
    tablePanel(title: "Recent Usage Log") {
      VStack(alignment: .leading, spacing: 8) {
        recentUsageHeader
        Divider().overlay(SerenityPalette.thinBorder)
        if filteredUsage.isEmpty {
          emptyPanelText("AI calls will appear here after usage is recorded.")
            .padding(.vertical, 12)
        } else {
          ScrollView(.vertical, showsIndicators: true) {
            LazyVStack(alignment: .leading, spacing: 0) {
              ForEach(Array(filteredUsage.prefix(24))) { row in
                HStack(spacing: 10) {
                  Text(formatDate(row.timestamp))
                    .font(SerenityType.caption)
                    .frame(width: 124, alignment: .leading)
                  Text(providerTitle(row.provider))
                    .font(SerenityType.caption)
                    .frame(width: 82, alignment: .leading)
                  Text(normalizedModel(row.model))
                    .font(SerenityType.caption)
                    .lineLimit(1)
                    .truncationMode(.middle)
                    .frame(maxWidth: .infinity, alignment: .leading)
                  Text(row.operation.label)
                    .font(SerenityType.caption)
                    .frame(width: 84, alignment: .leading)
                  Text(formatTokens(row.totalTokens))
                    .font(SerenityType.caption)
                    .frame(width: 90, alignment: .trailing)
                  Text(row.totalCostUSD.map(formatUSD) ?? "N/A")
                    .font(SerenityType.caption)
                    .frame(width: 84, alignment: .trailing)
                }
                .padding(.vertical, 7)
                Divider().overlay(SerenityPalette.thinBorder)
              }
            }
          }
          .frame(maxHeight: 360)
        }
      }
    }
  }

  private var recentUsageHeader: some View {
    HStack(spacing: 10) {
      Text("Time").frame(width: 124, alignment: .leading)
      Text("Provider").frame(width: 82, alignment: .leading)
      Text("Model").frame(maxWidth: .infinity, alignment: .leading)
      Text("Operation").frame(width: 84, alignment: .leading)
      Text("Tokens").frame(width: 90, alignment: .trailing)
      Text("Cost").frame(width: 84, alignment: .trailing)
    }
    .font(SerenityType.caption.weight(.semibold))
    .foregroundStyle(SerenityPalette.textSecondary)
  }

  @ViewBuilder
  private var missingRatesPanel: some View {
    if !missingRateKeys.isEmpty {
      VStack(alignment: .leading, spacing: 10) {
        HStack(alignment: .center, spacing: 10) {
          Label("Missing pricing for \(missingRateKeys.count) model\(missingRateKeys.count == 1 ? "" : "s")", systemImage: "exclamationmark.triangle.fill")
            .font(SerenityType.sectionTitle)
            .foregroundStyle(SerenityPalette.attention)
          Spacer()
          Button {
            Task { await refreshLiteLLM() }
          } label: {
            Label(refreshingLiteLLM ? "Refreshing" : "Fetch LiteLLM Prices", systemImage: "arrow.down.circle")
          }
          .buttonStyle(SerenitySecondaryButtonStyle())
          .hoverCursor(.pointingHand)
          .disabled(refreshingLiteLLM)
        }

        Text("These rows keep their token counts, but cost is unavailable until a matching provider/model rate exists.")
          .font(SerenityType.body)
          .foregroundStyle(SerenityPalette.textSecondary)

        SerenityFlowLayout(spacing: 8) {
          ForEach(missingRateKeys, id: \.self) { key in
            pill(key)
          }
        }
      }
      .padding(16)
      .background(SerenityPalette.panelBackground, in: RoundedRectangle(cornerRadius: 14, style: .continuous))
      .overlay(
        RoundedRectangle(cornerRadius: 14, style: .continuous)
          .stroke(Color.orange.opacity(0.35), lineWidth: 1)
      )
    }
  }

  private var rateEditorPanel: some View {
    tablePanel(title: "Provider Cost Table (USD per 1M tokens)") {
      VStack(alignment: .leading, spacing: 12) {
        rateForm

        HStack {
          Spacer()
          Button {
            Task { await appState.resetAIModelRatesToDefaults() }
          } label: {
            Label("Reset Defaults", systemImage: "arrow.counterclockwise")
              .frame(height: rateFormButtonLabelHeight)
          }
          .buttonStyle(SerenitySecondaryButtonStyle())
          .hoverCursor(.pointingHand)
        }

        rateHeader
        Divider().overlay(SerenityPalette.thinBorder)

        if sortedRates.isEmpty {
          emptyPanelText("No model rates available yet.")
            .padding(.vertical, 12)
        } else {
          ForEach(sortedRates) { rate in
            HStack(spacing: 10) {
              Text(providerTitle(rate.provider))
                .font(SerenityType.caption)
                .frame(width: 92, alignment: .leading)
              Text(rate.model)
                .font(SerenityType.caption)
                .lineLimit(1)
                .truncationMode(.middle)
                .frame(maxWidth: .infinity, alignment: .leading)
              Text(formatRate(rate.inputUSDPerMillion))
                .font(SerenityType.caption)
                .frame(width: 86, alignment: .trailing)
              Text(formatRate(rate.outputUSDPerMillion))
                .font(SerenityType.caption)
                .frame(width: 86, alignment: .trailing)
              pill(rate.source.rawValue.capitalized)
                .frame(width: 82, alignment: .leading)
              if rate.source == .seeded {
                Image(systemName: "lock")
                  .font(SerenityType.scaledSystem(size: 12, weight: .semibold))
                  .foregroundStyle(SerenityPalette.textSecondary)
                  .help("Seeded rates can be overridden or reset, but not deleted.")
                  .frame(width: 28, alignment: .trailing)
              } else {
                Button {
                  Task { await appState.deleteAIModelRate(provider: rate.provider, model: rate.model) }
                } label: {
                  Image(systemName: "trash")
                    .font(SerenityType.scaledSystem(size: 13, weight: .semibold))
                }
                .buttonStyle(.plain)
                .foregroundStyle(.red)
                .hoverCursor(.pointingHand)
                .help("Remove this provider/model rate")
                .frame(width: 28, alignment: .trailing)
              }
            }
            .padding(.vertical, 5)
            Divider().overlay(SerenityPalette.thinBorder)
          }
        }
      }
    }
  }

  private var rateForm: some View {
    ViewThatFits(in: .horizontal) {
      HStack(alignment: .bottom, spacing: 10) {
        providerPicker.frame(width: 190)
        rateTextField("Model", text: $rateModel).frame(minWidth: 300)
        rateNumberField("Input", value: $inputRate)
        rateNumberField("Output", value: $outputRate)
        saveRateButton
      }
      VStack(alignment: .leading, spacing: 10) {
        providerPicker.frame(maxWidth: 260)
        rateTextField("Model", text: $rateModel)
        HStack(spacing: 10) {
          rateNumberField("Input", value: $inputRate)
          rateNumberField("Output", value: $outputRate)
        }
        saveRateButton
      }
    }
  }

  private var rateFormControlHeight: CGFloat { 44 }

  private var rateFormButtonLabelHeight: CGFloat { rateFormControlHeight - 14 }

  private var providerPicker: some View {
    VStack(alignment: .leading, spacing: 6) {
      Text("Provider")
        .font(SerenityType.caption)
        .foregroundStyle(SerenityPalette.textSecondary)

      SerenityDropdownField(
        placeholder: "Provider",
        selection: $rateProvider,
        options: rateProviderDropdownOptions,
        maxMenuHeight: 180
      )
      .frame(maxWidth: .infinity, minHeight: rateFormControlHeight, maxHeight: rateFormControlHeight)
    }
  }

  private var rateProviderDropdownOptions: [SerenityDropdownOption<AIUsageProvider>] {
    AIUsageProvider.allCases.map { provider in
      SerenityDropdownOption(
        value: provider,
        title: providerTitle(provider),
        subtitle: rateProviderSubtitle(provider),
        systemImage: providerIcon(provider),
        tint: providerTint(provider)
      )
    }
  }

  private func rateTextField(_ title: String, text: Binding<String>) -> some View {
    VStack(alignment: .leading, spacing: 6) {
      Text(title)
        .font(SerenityType.caption)
        .foregroundStyle(SerenityPalette.textSecondary)
      TextField(title, text: text)
        .textFieldStyle(.plain)
        .serenityInputField()
        .frame(height: rateFormControlHeight)
    }
  }

  private func rateNumberField(_ title: String, value: Binding<Double>) -> some View {
    VStack(alignment: .leading, spacing: 6) {
      Text(title)
        .font(SerenityType.caption)
        .foregroundStyle(SerenityPalette.textSecondary)
      TextField(title, value: value, format: .number.precision(.fractionLength(4)))
        .textFieldStyle(.plain)
        .serenityInputField()
        .frame(height: rateFormControlHeight)
        .frame(width: 104)
    }
  }

  private var saveRateButton: some View {
    Button {
      let model = rateModel.trimmingCharacters(in: .whitespacesAndNewlines)
      Task {
        await appState.saveAIModelRate(
          provider: rateProvider,
          model: model,
          inputUSDPerMillion: inputRate,
          outputUSDPerMillion: outputRate
        )
        rateModel = ""
        inputRate = 0
        outputRate = 0
      }
    } label: {
      Label("Add / Update", systemImage: "plus.circle.fill")
        .frame(height: rateFormButtonLabelHeight)
    }
    .buttonStyle(SerenityPrimaryButtonStyle())
    .hoverCursor(.pointingHand)
    .disabled(rateModel.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
  }

  private var rateHeader: some View {
    HStack(spacing: 10) {
      Text("Provider").frame(width: 92, alignment: .leading)
      Text("Model").frame(maxWidth: .infinity, alignment: .leading)
      Text("Input").frame(width: 86, alignment: .trailing)
      Text("Output").frame(width: 86, alignment: .trailing)
      Text("Source").frame(width: 82, alignment: .leading)
      Text("").frame(width: 28)
    }
    .font(SerenityType.caption.weight(.semibold))
    .foregroundStyle(SerenityPalette.textSecondary)
  }

  private func tablePanel<Content: View>(title: String, @ViewBuilder content: () -> Content) -> some View {
    VStack(alignment: .leading, spacing: 12) {
      Text(title)
        .font(SerenityType.sectionTitle)
      content()
    }
    .padding(16)
    .frame(maxWidth: .infinity, alignment: .topLeading)
    .background(SerenityPalette.panelBackground, in: RoundedRectangle(cornerRadius: 14, style: .continuous))
    .overlay(
      RoundedRectangle(cornerRadius: 14, style: .continuous)
        .stroke(SerenityPalette.border, lineWidth: 1)
    )
  }

  private func groupedBreakdown(label: (AIUsageEntity) -> String) -> [BreakdownRow] {
    var grouped: [String: (calls: Int, tokens: Int, cost: Double)] = [:]
    for row in filteredUsage {
      let key = label(row)
      var entry = grouped[key, default: (calls: 0, tokens: 0, cost: 0)]
      entry.calls += 1
      entry.tokens += row.totalTokens
      entry.cost += row.totalCostUSD ?? 0
      grouped[key] = entry
    }

    return grouped.map { key, value in
      BreakdownRow(id: key, label: key, calls: value.calls, tokens: value.tokens, cost: value.cost)
    }
    .sorted {
      if $0.cost == $1.cost { return $0.tokens > $1.tokens }
      return $0.cost > $1.cost
    }
  }

  private var missingRateKeys: [String] {
    Array(Set(missingRateRows.map { "\(providerTitle($0.provider))/\(normalizedModel($0.model))" })).sorted()
  }

  private func refreshLiteLLM() async {
    refreshingLiteLLM = true
    defer { refreshingLiteLLM = false }
    await appState.refreshMissingAIModelRatesFromLiteLLM()
  }

  private func providerTitle(_ provider: AIUsageProvider) -> String {
    switch provider {
    case .openai: return "OpenAI"
    case .gemini: return "Gemini"
    case .anthropic: return "Anthropic"
    case .nvidia: return "NVIDIA NIM"
    case .custom: return "Custom"
    }
  }

  private func rateProviderSubtitle(_ provider: AIUsageProvider) -> String {
    switch provider {
    case .openai: return "OpenAI usage rates"
    case .gemini: return "Google Gemini usage rates"
    case .anthropic: return "Anthropic usage rates"
    case .nvidia: return "NVIDIA NIM usage rates"
    case .custom: return "Custom domain usage rates"
    }
  }

  private func providerIcon(_ provider: AIUsageProvider) -> String {
    switch provider {
    case .openai: return "sparkles"
    case .gemini: return "diamond.fill"
    case .anthropic: return "brain.head.profile"
    case .nvidia: return "cpu.fill"
    case .custom: return "globe"
    }
  }

  private func providerTint(_ provider: AIUsageProvider) -> Color {
    switch provider {
    case .openai: return SerenityPalette.accent
    case .gemini: return .purple
    case .anthropic: return .orange
    case .nvidia: return .green
    case .custom: return .teal
    }
  }

  private func normalizedModel(_ model: String?) -> String {
    let trimmed = model?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
    return trimmed.isEmpty ? "Unknown" : trimmed
  }

  private func chartPalette(count: Int) -> [Color] {
    let base: [Color] = [.blue, .green, .orange, .teal, .indigo, .mint, .pink]
    guard count > base.count else { return Array(base.prefix(max(count, 1))) }
    return Array(repeating: base, count: count / base.count + 1).flatMap { $0 }.prefix(count).map { $0 }
  }

  private func formatUSD(_ value: Double) -> String {
    let formatter = NumberFormatter()
    formatter.numberStyle = .currency
    formatter.currencyCode = "USD"
    formatter.minimumFractionDigits = 2
    formatter.maximumFractionDigits = value < 1 ? 4 : 2
    return formatter.string(from: NSNumber(value: value)) ?? "$0.00"
  }

  private func formatRate(_ value: Double) -> String {
    let formatter = NumberFormatter()
    formatter.numberStyle = .decimal
    formatter.minimumFractionDigits = 0
    formatter.maximumFractionDigits = 4
    return formatter.string(from: NSNumber(value: value)) ?? "0"
  }

  private func formatTokens(_ value: Int) -> String {
    let formatter = NumberFormatter()
    formatter.numberStyle = .decimal
    return formatter.string(from: NSNumber(value: value)) ?? "0"
  }

  private func formatDate(_ date: Date) -> String {
    date.formatted(date: .abbreviated, time: .shortened)
  }

  private func emptyPanelText(_ text: String) -> some View {
    Text(text)
      .font(SerenityType.body)
      .foregroundStyle(SerenityPalette.textSecondary)
      .frame(maxWidth: .infinity, alignment: .center)
  }

  private func pill(_ text: String) -> some View {
    Text(text)
      .font(SerenityType.caption)
      .foregroundStyle(SerenityPalette.textSecondary)
      .padding(.horizontal, 8)
      .padding(.vertical, 3)
      .background(SerenityPalette.panelBackgroundRaised, in: Capsule())
      .overlay(Capsule().stroke(SerenityPalette.thinBorder, lineWidth: 1))
  }
}

/// The stand-up board and everything downstream of it. Three columns you drag
/// between, because moving a card is how you say "that one's a blocker" and how
/// you carry yesterday's item into today — the two things this screen exists to
/// let you do.
struct StandupSectionView: View {
  @EnvironmentObject private var appState: AppState
  @Environment(\.serenityCompactLayout) private var compactLayout

  @State private var addingTo: StandupColumn?
  @State private var newCardTitle = ""
  @State private var isFormatSheetPresented = false
  @State private var showPasteRendering = false
  @State private var isEditingScript = false
  @State private var editedScript = ""
  @State private var reviseAsk = ""
  @State private var rememberAsk = false
  @State private var isFoldedExpanded = false
  @State private var openSwipeRowID: String?
  @FocusState private var addFieldFocused: Bool

  var body: some View {
    VStack(alignment: .leading, spacing: 20) {
      if let script = appState.standupScript {
        outputPanel(script)
      } else if let board = appState.standupBoard, board.hasAnythingToSay {
        boardPanel(board)
      } else {
        quietPanel
      }

      if !appState.standups.isEmpty {
        historyPanel
      }
    }
    // Keyed on the task list rather than on appearing: entering the section
    // straight after launch would otherwise gather from tasks that have not
    // loaded and report an honest-looking "nothing to report" for ever.
    // Reading the database again here instead would race the section's own
    // load and trip SQLite's lock.
    .task(id: appState.tasks.count) {
      guard appState.standupScript == nil, !appState.standupBoardEdited else { return }
      await appState.buildStandupBoard()
    }
    .sheet(isPresented: $isFormatSheetPresented) {
      StandupFormatSheet()
        .environmentObject(appState)
    }
  }

  // MARK: - Nothing to say

  private var quietPanel: some View {
    SerenityEmptyState(
      icon: "mic.slash",
      title: "Nothing to report yet",
      message: appState.standupBoard == nil
        ? "Gathering what has happened since your last stand-up."
        : "Nothing has moved since your last stand-up, and nothing is due. Add something by hand if you spent the day off the board."
    ) {
      HStack(spacing: 8) {
        Button("Start over") {
          Task { await appState.buildStandupBoard() }
        }
        .buttonStyle(SerenitySecondaryButtonStyle())
        .hoverCursor(.pointingHand)

        Button("Format") {
          isFormatSheetPresented = true
        }
        .buttonStyle(SerenitySecondaryButtonStyle())
        .hoverCursor(.pointingHand)
      }
    }
  }

  // MARK: - The board

  private func boardPanel(_ board: StandupBoard) -> some View {
    VStack(alignment: .leading, spacing: 16) {
      boardHeader(board)

      if compactLayout {
        phoneColumns(board)
      } else {
        deskColumns(board)
      }

      leavingOutTray(board)
      boardFooter
    }
    .padding(18)
    .frame(maxWidth: .infinity, alignment: .leading)
    .serenityPanel()
  }

  private func boardHeader(_ board: StandupBoard) -> some View {
    VStack(alignment: .leading, spacing: 10) {
      HStack(alignment: .firstTextBaseline, spacing: 10) {
        VStack(alignment: .leading, spacing: 4) {
          Text("Stand-up for \(Date().formatted(.dateTime.weekday(.wide)))")
            .font(SerenityType.sectionTitle)
            .foregroundStyle(SerenityPalette.textPrimary)
          Text(windowSubtitle(board.window))
            .font(SerenityType.caption)
            .foregroundStyle(SerenityPalette.textSecondary)
            .fixedSize(horizontal: false, vertical: true)
        }

        Spacer(minLength: 8)

        if !compactLayout {
          headerButtons
        }
      }

      if compactLayout {
        headerButtons
      }
    }
  }

  private var headerButtons: some View {
    HStack(spacing: 8) {
      Button {
        isFormatSheetPresented = true
      } label: {
        Label("Format", systemImage: "text.alignleft")
      }
      .buttonStyle(SerenitySecondaryButtonStyle())
      .hoverCursor(.pointingHand)

      Button("Start over") {
        Task { await appState.buildStandupBoard() }
      }
      .buttonStyle(SerenitySecondaryButtonStyle())
      .hoverCursor(.pointingHand)
    }
  }

  /// Says how the window was arrived at, because a suspiciously thin or fat
  /// stand-up should explain itself rather than look broken.
  private func windowSubtitle(_ window: StandupWindow) -> String {
    let span = StandupDateText.windowLabel(window, now: Date()).lowercased()
    switch window.anchor {
    case .lastStandup:
      return "\(span.prefix(1).uppercased() + span.dropFirst()) — your last stand-up. Drag a card to move it between columns."
    case .sameDay:
      return "Since this morning's stand-up. This one will be thin."
    case .previousWorkingDay:
      return "Since your previous working day. Serenity has no earlier stand-up to measure from."
    case .capped:
      return "Capped at \(StandupPlanner.windowCapDays) days — your last stand-up was longer ago than that."
    }
  }

  /// The columns read as one board rather than three cards of random height.
  /// A Grid row is what makes that work: inside a scroll view an HStack
  /// proposes an unbounded height, so `maxHeight: .infinity` on a column would
  /// stretch nothing. A grid cell gets the row's real height instead.
  private func deskColumns(_ board: StandupBoard) -> some View {
    Grid(horizontalSpacing: 14, verticalSpacing: 0) {
      GridRow {
        ForEach(StandupColumn.spoken) { column in
          columnPanel(column, cards: board.cards(in: column), stretch: true)
        }
      }
    }
  }

  private func phoneColumns(_ board: StandupBoard) -> some View {
    VStack(alignment: .leading, spacing: 14) {
      ForEach(StandupColumn.spoken) { column in
        columnPanel(column, cards: board.cards(in: column), stretch: false)
      }
    }
  }

  private func columnPanel(_ column: StandupColumn, cards: [StandupCard], stretch: Bool) -> some View {
    VStack(alignment: .leading, spacing: 10) {
      HStack(spacing: 8) {
        Image(systemName: column.systemImage)
          .font(SerenityType.scaledSystem(size: 13, weight: .semibold))
          .foregroundStyle(tint(for: column))
        Text(columnTitle(column))
          .font(SerenityType.bodyLarge.weight(.semibold))
          .foregroundStyle(SerenityPalette.textPrimary)
        Text("\(cards.count)")
          .font(SerenityType.caption)
          .foregroundStyle(SerenityPalette.textSecondary)
          .padding(.horizontal, 7)
          .padding(.vertical, 2)
          .background(SerenityPalette.panelBackgroundRaised, in: Capsule())
        Spacer(minLength: 0)
      }

      ForEach(cards) { card in
        cardRow(card)
      }

      if cards.isEmpty {
        Text(column == .blocked ? "Drop a card here to raise it as a blocker" : "Nothing here")
          .font(SerenityType.caption)
          .foregroundStyle(SerenityPalette.textSecondary)
          .frame(maxWidth: .infinity)
          .padding(.vertical, 18)
          .background(
            RoundedRectangle(cornerRadius: 10, style: .continuous)
              .strokeBorder(style: StrokeStyle(lineWidth: 1, dash: [4, 4]))
              .foregroundStyle(SerenityPalette.border)
          )
      }

      addControl(for: column)
    }
    .padding(14)
    .frame(maxWidth: .infinity, maxHeight: stretch ? .infinity : nil, alignment: .topLeading)
    .background(SerenityPalette.panelBackgroundRaised, in: RoundedRectangle(cornerRadius: 12, style: .continuous))
    .dropDestination(for: String.self) { ids, _ in
      guard let id = ids.first else { return false }
      appState.moveStandupCard(id: id, to: column)
      return true
    }
  }

  private func columnTitle(_ column: StandupColumn) -> String {
    guard column == .since, let window = appState.standupBoard?.window else { return column.title }
    return StandupDateText.windowLabel(window, now: Date())
  }

  private func tint(for column: StandupColumn) -> Color {
    switch column {
    case .since:
      return .green
    case .today:
      return SerenityPalette.accent
    case .blocked:
      return .red
    case .leftOut:
      return SerenityPalette.textSecondary
    }
  }

  @ViewBuilder
  private func cardRow(_ card: StandupCard) -> some View {
    let content = VStack(alignment: .leading, spacing: 5) {
      Text(card.title)
        .font(SerenityType.body)
        .foregroundStyle(SerenityPalette.textPrimary)
        .fixedSize(horizontal: false, vertical: true)

      Text(card.fact)
        .font(SerenityType.caption)
        .foregroundStyle(SerenityPalette.textSecondary)
        .fixedSize(horizontal: false, vertical: true)

      if card.source.isGuess {
        provenanceChip(card.source.label, tint: .red)
      } else if card.source == .manual {
        provenanceChip(card.source.label, tint: SerenityPalette.accent)
      }

      if let saidLast = card.saidLast {
        // Neutral on purpose: something you mentioned last time is usually
        // still today's work, so this is information, not a nudge to drop it.
        Label("Said last time: \(saidLast)", systemImage: "arrow.counterclockwise")
          .font(SerenityType.caption)
          .foregroundStyle(SerenityPalette.textSecondary)
          .padding(.horizontal, 8)
          .padding(.vertical, 3)
          .background(SerenityPalette.panelBackground, in: Capsule())
          .fixedSize(horizontal: false, vertical: true)
      }
    }
    .padding(.horizontal, 12)
    .padding(.vertical, 11)
    .frame(maxWidth: .infinity, alignment: .leading)
    .background(SerenityPalette.innerCardBackground, in: RoundedRectangle(cornerRadius: 10, style: .continuous))
    .overlay(
      RoundedRectangle(cornerRadius: 10, style: .continuous)
        .stroke(card.saidLast == nil ? Color.clear : SerenityPalette.accent.opacity(0.3), lineWidth: 1)
    )
    .contentShape(RoundedRectangle(cornerRadius: 10, style: .continuous))
    .draggable(card.id)
    // Drag has no keyboard or VoiceOver path, so every move is also a menu
    // item. The phone uses the same list.
    .contextMenu {
      ForEach(moveTargets(from: card.column)) { target in
        Button("Move to \(target.title)") {
          appState.moveStandupCard(id: card.id, to: target)
        }
      }
      Divider()
      Button("Remove", role: .destructive) {
        appState.removeStandupCard(id: card.id)
      }
    }

#if os(iOS)
    content
      .serenitySwipeActions(
        rowID: card.id,
        openRowID: $openSwipeRowID,
        actions: swipeActions(for: card)
      )
#else
    content
#endif
  }

#if os(iOS)
  /// Swiping moves a card to its neighbouring column, which is the phone's
  /// stand-in for dragging across the board.
  private func swipeActions(for card: StandupCard) -> [SerenitySwipeAction] {
    moveTargets(from: card.column).prefix(2).map { target in
      SerenitySwipeAction(
        id: "\(card.id):\(target.rawValue)",
        title: target.title,
        systemImage: target == .leftOut ? "tray" : "arrow.right",
        tint: target == .leftOut ? SerenityPalette.textSecondary : SerenityPalette.accent
      ) {
        appState.moveStandupCard(id: card.id, to: target)
      }
    }
  }
#endif

  private func moveTargets(from column: StandupColumn) -> [StandupColumn] {
    ([.since, .today, .blocked, .leftOut] as [StandupColumn]).filter { $0 != column }
  }

  private func provenanceChip(_ text: String, tint: Color) -> some View {
    Text(text)
      .font(SerenityType.caption)
      .foregroundStyle(tint)
      .padding(.horizontal, 8)
      .padding(.vertical, 3)
      .background(tint.opacity(0.14), in: Capsule())
  }

  @ViewBuilder
  private func addControl(for column: StandupColumn) -> some View {
    if addingTo == column {
      HStack(spacing: 8) {
        TextField("What happened?", text: $newCardTitle)
          .textFieldStyle(.plain)
          .serenityInputField()
          .focused($addFieldFocused)
          .onSubmit { commitNewCard(to: column) }

        Button("Add") {
          commitNewCard(to: column)
        }
        .buttonStyle(SerenityPrimaryButtonStyle())
        .hoverCursor(.pointingHand)
        .disabled(newCardTitle.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
      }
    } else {
      Button {
        addingTo = column
        newCardTitle = ""
        addFieldFocused = true
      } label: {
        Label(column == .blocked ? "Add a blocker" : "Add", systemImage: "plus")
          .font(SerenityType.bodyMedium)
          .foregroundStyle(SerenityPalette.textSecondary)
          .frame(maxWidth: .infinity)
          .padding(.vertical, 10)
          .background(
            RoundedRectangle(cornerRadius: 10, style: .continuous)
              .strokeBorder(style: StrokeStyle(lineWidth: 1, dash: [4, 4]))
              .foregroundStyle(SerenityPalette.border)
          )
      }
      .buttonStyle(.plain)
      .hoverCursor(.pointingHand)
    }
  }

  private func commitNewCard(to column: StandupColumn) {
    appState.addStandupCard(title: newCardTitle, to: column)
    newCardTitle = ""
    addingTo = nil
    addFieldFocused = false
  }

  /// Dropping a card needs a destination and a way back, or excluding
  /// something is a one-way door you cannot audit before you speak.
  private func leavingOutTray(_ board: StandupBoard) -> some View {
    let cards = board.cards(in: .leftOut)

    return VStack(alignment: .leading, spacing: 8) {
      HStack(spacing: 8) {
        Image(systemName: "tray")
          .font(SerenityType.scaledSystem(size: 12, weight: .semibold))
          .foregroundStyle(SerenityPalette.textSecondary)
        Text("Leaving out")
          .font(SerenityType.bodyMedium)
          .foregroundStyle(SerenityPalette.textSecondary)
        Text(cards.isEmpty ? "Drag anything here to keep it out of the script" : "Drag back to include")
          .font(SerenityType.caption)
          .foregroundStyle(SerenityPalette.textSecondary.opacity(0.8))
        Spacer(minLength: 0)
      }

      if !cards.isEmpty {
        SerenityFlowLayout(spacing: 8) {
          ForEach(cards) { card in
            HStack(spacing: 6) {
              Text(card.title)
                .font(SerenityType.caption)
                .foregroundStyle(SerenityPalette.textSecondary)
              Button {
                appState.moveStandupCard(id: card.id, to: .today)
              } label: {
                Image(systemName: "arrow.uturn.backward")
                  .font(SerenityType.scaledSystem(size: 10, weight: .semibold))
              }
              .buttonStyle(.plain)
              .hoverCursor(.pointingHand)
              .accessibilityLabel("Put \(card.title) back in Today")
            }
            .padding(.horizontal, 10)
            .padding(.vertical, 7)
            .background(SerenityPalette.panelBackgroundRaised, in: Capsule())
            .draggable(card.id)
          }
        }
      }
    }
    .padding(12)
    .frame(maxWidth: .infinity, alignment: .leading)
    .background(
      RoundedRectangle(cornerRadius: 12, style: .continuous)
        .strokeBorder(style: StrokeStyle(lineWidth: 1, dash: [5, 4]))
        .foregroundStyle(SerenityPalette.thinBorder)
    )
    .dropDestination(for: String.self) { ids, _ in
      guard let id = ids.first else { return false }
      appState.moveStandupCard(id: id, to: .leftOut)
      return true
    }
  }

  private var boardFooter: some View {
    VStack(alignment: .leading, spacing: 8) {
      HStack(spacing: 10) {
        Picker("Length", selection: lengthBinding) {
          ForEach(StandupLength.allCases, id: \.self) { length in
            Text(length.title).tag(length)
          }
        }
        .pickerStyle(.segmented)
        .labelsHidden()
        .frame(maxWidth: compactLayout ? .infinity : 260)

        if !compactLayout {
          Spacer(minLength: 8)
          writeButton
        }
      }

      if compactLayout {
        writeButton
          .frame(maxWidth: .infinity)
      }

      Text("Your format instruction wins wherever it disagrees with this.")
        .font(SerenityType.caption)
        .foregroundStyle(SerenityPalette.textSecondary)
    }
    .padding(.top, 4)
  }

  private var lengthBinding: Binding<StandupLength> {
    Binding(
      get: { appState.aiSettings.resolvedStandupLength },
      set: { length in Task { await appState.setStandupLength(length) } }
    )
  }

  private var writeButton: some View {
    Button {
      Task { await appState.writeStandup() }
    } label: {
      if appState.standupIsWriting {
        Label("Writing\u{2026}", systemImage: "hourglass")
      } else {
        Text("Write my stand-up")
      }
    }
    .buttonStyle(SerenityPrimaryButtonStyle())
    .hoverCursor(.pointingHand)
    .disabled(appState.standupIsWriting)
  }

  // MARK: - The finished stand-up

  private func outputPanel(_ script: StandupScript) -> some View {
    VStack(alignment: .leading, spacing: 16) {
      HStack(alignment: .firstTextBaseline, spacing: 10) {
        VStack(alignment: .leading, spacing: 4) {
          Text(Date().formatted(.dateTime.weekday(.wide).day().month(.wide)))
            .font(SerenityType.sectionTitle)
            .foregroundStyle(SerenityPalette.textPrimary)
          Text("\(script.wordCount) words \u{00B7} about \(script.spokenSeconds) seconds out loud")
            .font(SerenityType.caption)
            .foregroundStyle(SerenityPalette.textSecondary)
        }

        Spacer(minLength: 8)

        if !appState.standupWrittenByModel {
          Text("No AI key")
            .font(SerenityType.caption)
            .padding(.horizontal, 8)
            .padding(.vertical, 3)
            .background(SerenityPalette.panelBackgroundRaised, in: Capsule())
            .foregroundStyle(SerenityPalette.textSecondary)
        }
      }

      Picker("Rendering", selection: $showPasteRendering) {
        Text("Out loud").tag(false)
        Text("To paste").tag(true)
      }
      .pickerStyle(.segmented)
      .labelsHidden()
      .frame(maxWidth: compactLayout ? .infinity : 260)

      if isEditingScript {
        TextEditor(text: $editedScript)
          .serenityTextArea(minHeight: 160)
      } else if showPasteRendering, !script.sections.isEmpty {
        sectionBlocks(script.sections)
      } else {
        Text(showPasteRendering ? script.paste : script.spoken)
          .font(SerenityType.scaledSystem(size: showPasteRendering ? 14 : 19, weight: .regular))
          .foregroundStyle(SerenityPalette.textPrimary)
          .lineSpacing(showPasteRendering ? 3 : 7)
          .textSelection(.enabled)
          .fixedSize(horizontal: false, vertical: true)
          .frame(maxWidth: .infinity, alignment: .leading)
          .padding(18)
          .background(SerenityPalette.innerCardBackground, in: RoundedRectangle(cornerRadius: 12, style: .continuous))
      }

      if !script.folded.isEmpty {
        foldedStrip(script.folded)
      }

      if appState.standupWrittenByModel, !isEditingScript {
        reviseBar
      }

      outputFooter(script)
    }
    .padding(18)
    .frame(maxWidth: .infinity, alignment: .leading)
    .serenityPanel()
  }

  /// The stand-up drawn as the parts the model reported. The alternative is a
  /// slab of markdown with its own asterisks showing, which is what a plain
  /// text view makes of it.
  private func sectionBlocks(_ sections: [StandupSection]) -> some View {
    VStack(alignment: .leading, spacing: 0) {
      ForEach(Array(sections.enumerated()), id: \.offset) { index, section in
        VStack(alignment: .leading, spacing: 9) {
          if !section.label.isEmpty || !section.title.isEmpty {
            HStack(alignment: .firstTextBaseline, spacing: 10) {
              if !section.label.isEmpty {
                Text(section.label.uppercased())
                  .font(SerenityType.scaledSystem(size: 11, weight: .bold))
                  .kerning(0.6)
                  .foregroundStyle(SerenityPalette.accent)
                  .padding(.horizontal, 8)
                  .padding(.vertical, 4)
                  .background(
                    SerenityPalette.activeItemBackground,
                    in: RoundedRectangle(cornerRadius: 6, style: .continuous)
                  )
              }

              if !section.title.isEmpty {
                Text(section.title)
                  .font(SerenityType.scaledSystem(size: 15, weight: .semibold))
                  .foregroundStyle(SerenityPalette.textPrimary)
                  .fixedSize(horizontal: false, vertical: true)
              }

              Spacer(minLength: 0)
            }
          }

          if !section.body.isEmpty {
            sectionBody(section.body)
          }
        }
        .frame(maxWidth: .infinity, alignment: .leading)

        if index < sections.count - 1 {
          Rectangle()
            .fill(SerenityPalette.border)
            .frame(height: 1)
            .padding(.vertical, 15)
        }
      }
    }
    .textSelection(.enabled)
    .frame(maxWidth: .infinity, alignment: .leading)
    .padding(18)
    .background(SerenityPalette.innerCardBackground, in: RoundedRectangle(cornerRadius: 12, style: .continuous))
  }

  /// A body is prose, except when the model (or the no-key fallback) wrote it
  /// as a list. A dash at the start of a line is the one piece of markdown
  /// worth drawing rather than showing.
  private func sectionBody(_ body: String) -> some View {
    let lines = body
      .components(separatedBy: .newlines)
      .map { $0.trimmingCharacters(in: .whitespaces) }
      .filter { !$0.isEmpty }

    return VStack(alignment: .leading, spacing: 6) {
      ForEach(Array(lines.enumerated()), id: \.offset) { _, line in
        if line.hasPrefix("- ") || line.hasPrefix("\u{2022} ") {
          HStack(alignment: .firstTextBaseline, spacing: 9) {
            Text("\u{2022}")
              .foregroundStyle(SerenityPalette.textSecondary)
            Text(String(line.dropFirst(2)))
              .fixedSize(horizontal: false, vertical: true)
            Spacer(minLength: 0)
          }
        } else {
          Text(line)
            .fixedSize(horizontal: false, vertical: true)
            .frame(maxWidth: .infinity, alignment: .leading)
        }
      }
    }
    .font(SerenityType.scaledSystem(size: 14, weight: .regular))
    .foregroundStyle(SerenityPalette.textPrimary.opacity(0.86))
    .lineSpacing(3)
  }

  /// Changing the wording by saying what to change. The manual editor stays in
  /// the footer for the surgical fix, but a stand-up is rewritten every
  /// morning, so an instruction outlives the edit it replaces.
  private var reviseBar: some View {
    VStack(alignment: .leading, spacing: 11) {
      Text("Change it by asking")
        .font(SerenityType.caption)
        .foregroundStyle(SerenityPalette.textSecondary)

      HStack(spacing: 8) {
        TextField("Trim P1 and drop the Slack link", text: $reviseAsk)
          .textFieldStyle(.plain)
          .serenityInputField()
          .onSubmit { submitRevise() }
          .disabled(appState.standupIsRevising)

        Button(appState.standupIsRevising ? "Rewriting\u{2026}" : "Rewrite") {
          submitRevise()
        }
        .buttonStyle(SerenityPrimaryButtonStyle())
        .hoverCursor(.pointingHand)
        .disabled(appState.standupIsRevising || reviseAsk.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
      }

      HStack(spacing: 7) {
        ForEach(StandupWriter.reviseSuggestions, id: \.self) { suggestion in
          Button(suggestion) {
            reviseAsk = suggestion
            submitRevise()
          }
          .buttonStyle(SerenitySecondaryButtonStyle())
          .hoverCursor(.pointingHand)
          .disabled(appState.standupIsRevising)
        }
        Spacer(minLength: 0)
      }

      Toggle(isOn: $rememberAsk) {
        Text("Remember this for next time")
          .font(SerenityType.caption)
          .foregroundStyle(SerenityPalette.textSecondary)
      }
      .serenitySwitch()
    }
    .padding(14)
    .frame(maxWidth: .infinity, alignment: .leading)
    .background(SerenityPalette.innerCardBackground, in: RoundedRectangle(cornerRadius: 12, style: .continuous))
  }

  private func submitRevise() {
    let ask = reviseAsk
    guard !ask.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else { return }

    Task {
      await appState.reviseStandup(ask: ask, remember: rememberAsk)
      reviseAsk = ""
      rememberAsk = false
    }
  }

  /// Where "concise" and "nothing left out" both hold: the script stays short,
  /// and the specifics it compressed stay one glance away for the follow-up.
  private func foldedStrip(_ folded: [String]) -> some View {
    VStack(alignment: .leading, spacing: 8) {
      Button {
        withAnimation(.easeInOut(duration: 0.15)) { isFoldedExpanded.toggle() }
      } label: {
        HStack(spacing: 7) {
          Image(systemName: isFoldedExpanded ? "chevron.down" : "chevron.right")
            .font(SerenityType.scaledSystem(size: 10, weight: .semibold))
          Text("Detail it folded away — \(folded.count)")
            .font(SerenityType.caption)
          Spacer(minLength: 0)
        }
        .foregroundStyle(SerenityPalette.textSecondary)
        .contentShape(Rectangle())
      }
      .buttonStyle(.plain)
      .hoverCursor(.pointingHand)

      if isFoldedExpanded {
        VStack(alignment: .leading, spacing: 6) {
          ForEach(Array(folded.enumerated()), id: \.offset) { _, line in
            Text("\u{00B7} \(line)")
              .font(SerenityType.body)
              .foregroundStyle(SerenityPalette.textSecondary)
              .fixedSize(horizontal: false, vertical: true)
          }
        }
      }
    }
    .padding(12)
    .frame(maxWidth: .infinity, alignment: .leading)
    .background(SerenityPalette.panelBackgroundRaised, in: RoundedRectangle(cornerRadius: 11, style: .continuous))
  }

  private func outputFooter(_ script: StandupScript) -> some View {
    VStack(alignment: .leading, spacing: 10) {
      Toggle(isOn: $appState.standupSaveToJournal) {
        Text("Save as today's journal entry")
          .font(SerenityType.body)
          .foregroundStyle(SerenityPalette.textSecondary)
      }
      .serenitySwitch()

      HStack(spacing: 8) {
        Button(isEditingScript ? "Done editing" : "Edit wording myself") {
          if isEditingScript {
            appState.updateStandupScript(spoken: editedScript)
            isEditingScript = false
          } else {
            editedScript = script.spoken
            showPasteRendering = false
            isEditingScript = true
          }
        }
        .buttonStyle(SerenitySecondaryButtonStyle())
        .hoverCursor(.pointingHand)

        Button("Back to the list") {
          appState.standupScript = nil
        }
        .buttonStyle(SerenitySecondaryButtonStyle())
        .hoverCursor(.pointingHand)

        Spacer(minLength: 8)

        Button("Copy") {
          StandupClipboard.copy(showPasteRendering ? script.paste : script.spoken)
          appState.showToast("Copied")
        }
        .buttonStyle(SerenitySecondaryButtonStyle())
        .hoverCursor(.pointingHand)

        Button("Save") {
          Task { await appState.saveStandup() }
        }
        .buttonStyle(SerenityPrimaryButtonStyle())
        .hoverCursor(.pointingHand)
      }
    }
  }

  // MARK: - What you said before

  private var historyPanel: some View {
    VStack(alignment: .leading, spacing: 10) {
      Text("Earlier stand-ups")
        .font(SerenityType.sectionTitle)
        .foregroundStyle(SerenityPalette.textPrimary)

      ForEach(appState.standups.prefix(10)) { standup in
        VStack(alignment: .leading, spacing: 5) {
          HStack(spacing: 8) {
            Text(standup.generatedAt.formatted(.dateTime.weekday(.wide).day().month(.abbreviated)))
              .font(SerenityType.bodyMedium)
              .foregroundStyle(SerenityPalette.textPrimary)
            Spacer(minLength: 8)
            Text("\(standup.items.filter { $0.column != .leftOut }.count) items")
              .font(SerenityType.caption)
              .foregroundStyle(SerenityPalette.textSecondary)
          }

          Text(standup.spoken)
            .font(SerenityType.body)
            .foregroundStyle(SerenityPalette.textSecondary)
            .lineLimit(3)
            .fixedSize(horizontal: false, vertical: true)
        }
        .padding(12)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(SerenityPalette.innerCardBackground, in: RoundedRectangle(cornerRadius: 10, style: .continuous))
        .contextMenu {
          Button("Copy") {
            StandupClipboard.copy(standup.spoken)
            appState.showToast("Copied")
          }
          Button("Delete", role: .destructive) {
            Task { await appState.deleteStandup(id: standup.id) }
          }
        }
      }
    }
    .padding(18)
    .frame(maxWidth: .infinity, alignment: .leading)
    .serenityPanel()
  }
}

/// The standing instruction that shapes the words. Reachable from the board's
/// header as well as Settings, because the moment you learn the format is wrong
/// is the moment you walk out of the stand-up.
private struct StandupFormatSheet: View {
  @EnvironmentObject private var appState: AppState
  @Environment(\.dismiss) private var dismiss

  @State private var instruction = ""
  @State private var justForToday = false

  var body: some View {
    VStack(alignment: .leading, spacing: 16) {
      VStack(alignment: .leading, spacing: 4) {
        Text("How your team runs stand-up")
          .font(SerenityType.sectionTitle)
          .foregroundStyle(SerenityPalette.textPrimary)
        Text("Plain English. This shapes the words, not what gets gathered.")
          .font(SerenityType.body)
          .foregroundStyle(SerenityPalette.textSecondary)
      }

      VStack(alignment: .leading, spacing: 8) {
        Text("Start from one of these, then edit it")
          .font(SerenityType.caption)
          .foregroundStyle(SerenityPalette.textSecondary)

        SerenityFlowLayout(spacing: 8) {
          ForEach(StandupWriter.presets) { preset in
            Button(preset.title) {
              instruction = preset.instruction
            }
            .buttonStyle(SerenityPillButtonStyle(selected: instruction == preset.instruction))
            .hoverCursor(.pointingHand)
          }
        }
      }

      TextEditor(text: $instruction)
        .serenityTextArea(minHeight: 150)

      Text("Easier than writing rules: paste a stand-up that went down well and say \u{201C}like this one\u{201D}.")
        .font(SerenityType.caption)
        .foregroundStyle(SerenityPalette.textSecondary)
        .fixedSize(horizontal: false, vertical: true)

      Toggle(isOn: $justForToday) {
        Text("Just for today, don't save it")
          .font(SerenityType.body)
          .foregroundStyle(SerenityPalette.textSecondary)
      }
      .serenitySwitch()

      HStack(spacing: 8) {
        Spacer(minLength: 0)

        Button("Cancel") { dismiss() }
          .buttonStyle(SerenitySecondaryButtonStyle())
          .hoverCursor(.pointingHand)

        Button(justForToday ? "Use for today" : "Save format") {
          Task {
            if justForToday {
              await appState.writeStandup(instructionOverride: instruction)
            } else {
              await appState.setStandupFormat(instruction)
            }
            dismiss()
          }
        }
        .buttonStyle(SerenityPrimaryButtonStyle())
        .hoverCursor(.pointingHand)
      }
    }
    .padding(22)
    .frame(maxWidth: .infinity, alignment: .leading)
    .background(SerenityPalette.panelBackground)
    .serenityDesktopSheetSize(minWidth: 560, minHeight: 520)
    .onAppear {
      instruction = appState.aiSettings.resolvedStandupFormat
    }
  }
}

enum StandupClipboard {
  static func copy(_ text: String) {
#if os(macOS)
    NSPasteboard.general.clearContents()
    NSPasteboard.general.setString(text, forType: .string)
#else
    UIPasteboard.general.string = text
#endif
  }
}

private struct DatabaseSectionView: View {
  @EnvironmentObject private var appState: AppState
  @Environment(\.serenityCompactLayout) private var compactLayout

  var body: some View {
    VStack(alignment: .leading, spacing: 16) {
      HStack {
        Spacer()
        Button("Refresh") {
          Task {
            await appState.refreshCoreWorkflowData()
            await appState.refreshDatabaseManagement()
            await appState.refreshActiveBackendValidation()
            await appState.refreshBackendDiagnostics()
          }
        }
        .buttonStyle(SerenitySecondaryButtonStyle())
        .hoverCursor(.pointingHand)
        .controlSize(.large)
      }

      HStack(spacing: 10) {
        Image(systemName: "checkmark.circle.fill")
          .foregroundStyle(.green)
        Text("Connected to \(appState.backendSelectionState.activeProfile.title.uppercased())")
          .font(SerenityType.sectionTitle)
        Spacer()
      }
      .padding(.horizontal, 14)
      .padding(.vertical, 10)
      .background(Color.green.opacity(0.12), in: RoundedRectangle(cornerRadius: 12, style: .continuous))
      .overlay(
        RoundedRectangle(cornerRadius: 12, style: .continuous)
          .stroke(Color.green.opacity(0.45), lineWidth: 1)
      )

      DatabaseBackendConfigurationPanel()

      if compactLayout {
        VStack(alignment: .leading, spacing: 16) {
          databaseStatisticsPanel
          databaseSidePanels
        }
      } else {
        HStack(alignment: .top, spacing: 16) {
          databaseStatisticsPanel
            .frame(maxWidth: .infinity)

          databaseSidePanels
            .frame(width: 320)
        }
      }

      GroupBox("Diagnostics") {
        VStack(alignment: .leading, spacing: 6) {
          if appState.databaseManagementLines.isEmpty {
            Text("No diagnostics available yet.")
              .foregroundStyle(SerenityPalette.textSecondary)
          } else {
            ForEach(appState.databaseManagementLines, id: \.self) { line in
              Text(line)
                .font(SerenityType.caption)
                .textSelection(.enabled)
            }
          }
        }
        .padding(.top, 8)
      }

      GroupBox("Backend Diagnostics") {
        VStack(alignment: .leading, spacing: 8) {
          if appState.backendDiagnosticsLines.isEmpty {
            Text("No backend diagnostics available yet.")
              .foregroundStyle(SerenityPalette.textSecondary)
          } else {
            ForEach(appState.backendDiagnosticsLines, id: \.self) { line in
              Text(line)
                .font(SerenityType.caption)
                .foregroundStyle(SerenityPalette.textSecondary)
                .textSelection(.enabled)
            }
          }

          Button {
            Task {
              await appState.refreshActiveBackendValidation()
              await appState.refreshBackendDiagnostics()
            }
          } label: {
            Label("Refresh backend diagnostics", systemImage: "arrow.clockwise")
          }
          .buttonStyle(SerenitySecondaryButtonStyle())
          .hoverCursor(.pointingHand)
        }
        .padding(.top, 8)
      }
    }
    .task {
      await appState.refreshActiveBackendValidation()
      await appState.refreshBackendDiagnostics()
    }
  }


  private var databaseStatisticsPanel: some View {
    GroupBox("Database Statistics") {
        VStack(alignment: .leading, spacing: 14) {
          if compactLayout {
            LazyVGrid(columns: [GridItem(.flexible()), GridItem(.flexible())], spacing: 10) {
              databaseStatMetricCards
            }
          } else {
            HStack(spacing: 10) {
              databaseStatMetricCards
            }
          }

          VStack(alignment: .leading, spacing: 8) {
            Text("Record Breakdown")
              .font(SerenityType.sectionTitle)

            breakdownRow("Tasks", value: "\(appState.tasks.count)")
            breakdownRow("Projects", value: "\(appState.projects.count)")
            breakdownRow("Journal Entries", value: "\(appState.journalEntries.count)")
            breakdownRow("Goals", value: "\(appState.goals.count)")
          }

          Divider()
            .overlay(SerenityPalette.thinBorder)

          VStack(alignment: .leading, spacing: 8) {
            Text("Performance Metrics")
              .font(SerenityType.sectionTitle)

            breakdownRow("Integrity Check", value: appState.databaseIntegrityCheckResult)
            breakdownRow("Last Backup", value: appState.lastDatabaseBackupPath == nil ? "Not created" : "Available")
            breakdownRow("Last Export", value: appState.lastDatabaseExportPath == nil ? "Not exported" : "Available")
          }
        }
        .padding(.top, 4)
      }
      .frame(maxWidth: .infinity)
  }

  @ViewBuilder
  private var databaseStatMetricCards: some View {
    statMetricCard(title: "Size", value: sqlitePath == nil ? "N/A" : "Local")
    statMetricCard(title: "Records", value: "\(recordCount)")
    statMetricCard(title: "Tasks", value: "\(appState.tasks.count)")
    statMetricCard(title: "Error Rate", value: databaseHealthErrorRate)
  }

  private var databaseSidePanels: some View {
    VStack(spacing: 16) {
      GroupBox("Quick Actions") {
        VStack(alignment: .leading, spacing: 10) {
          Button("Create Backup") {
            Task { await appState.createDatabaseBackup() }
          }
          .buttonStyle(SerenityPrimaryButtonStyle())
          .hoverCursor(.pointingHand)
          .serenityFullWidthOnCompact(compactLayout)

          Button("Integrity Check") {
            Task { await appState.runDatabaseIntegrityCheck() }
          }
          .buttonStyle(SerenitySecondaryButtonStyle())
          .hoverCursor(.pointingHand)
          .serenityFullWidthOnCompact(compactLayout)

          Button("Export Snapshot") {
            Task { await appState.exportCoreDataSnapshot() }
          }
          .buttonStyle(SerenitySecondaryButtonStyle())
          .hoverCursor(.pointingHand)
          .serenityFullWidthOnCompact(compactLayout)

          Button("Run Bootstrap") {
            Task { await appState.bootstrapLocalDatabase() }
          }
          .buttonStyle(SerenitySecondaryButtonStyle())
          .hoverCursor(.pointingHand)
          .serenityFullWidthOnCompact(compactLayout)
        }
        .padding(.top, 4)
      }

      GroupBox("Current Configuration") {
        VStack(alignment: .leading, spacing: 6) {
          breakdownRow("Database Type", value: appState.backendSelectionState.activeProfile.title)
          breakdownRow("SQLite Path", value: sqlitePath ?? "Unavailable")
        }
        .padding(.top, 4)
      }
    }
  }

  private var recordCount: Int {
    appState.tasks.count + appState.projects.count + appState.journalEntries.count + appState.goals.count
  }

  private var sqlitePath: String? {
    appState.databaseManagementLines
      .first(where: { $0.hasPrefix("SQLite path: ") })?
      .replacingOccurrences(of: "SQLite path: ", with: "")
  }

  private var databaseHealthErrorRate: String {
    appState.databaseIntegrityCheckResult.lowercased().contains("ok") ? "0%" : "N/A"
  }

  private func breakdownRow(_ label: String, value: String) -> some View {
    HStack {
      Text(label)
        .foregroundStyle(SerenityPalette.textSecondary)
      Spacer()
      Text(value)
        .lineLimit(1)
    }
    .font(SerenityType.body)
  }

  private func statMetricCard(title: String, value: String) -> some View {
    VStack(alignment: .leading, spacing: 6) {
      Text(title.uppercased())
        .font(SerenityType.scaledSystem(size: 10, weight: .regular))
        .foregroundStyle(SerenityPalette.textSecondary)
      Text(value)
        .font(SerenityType.pageTitle)
    }
    .padding(.horizontal, 12)
    .padding(.vertical, 10)
    .frame(maxWidth: .infinity, alignment: .leading)
    .background(SerenityPalette.innerCardBackground, in: RoundedRectangle(cornerRadius: 12, style: .continuous))
    .overlay(
      RoundedRectangle(cornerRadius: 12, style: .continuous)
        .stroke(SerenityPalette.thinBorder, lineWidth: 1)
    )
  }
}

private struct DatabaseBackendConfigurationPanel: View {
  @EnvironmentObject private var appState: AppState
  @Environment(\.serenityCompactLayout) private var compactLayout
  @State private var cloudBaseURL = ""
  @State private var cloudAccessToken = ""
  @State private var postgresHost = ""
  @State private var postgresPort = "5432"
  @State private var postgresDatabase = ""
  @State private var postgresUsername = ""
  @State private var postgresPassword = ""
  @State private var postgresSSLMode = "require"
  @State private var backendConfigProfile: BackendProfile = .serenityCloud
  @State private var loadedStoredValues = false

  private let postgresSSLModes = ["disable", "prefer", "require", "verify-ca", "verify-full"]

  var body: some View {
    settingsPanel(
      title: "Backend Configuration",
      subtitle: "Data residency and connectivity",
      systemImage: "server.rack",
      tint: backendValidation.isAvailable ? .green : .orange
    ) {
      VStack(alignment: .leading, spacing: 14) {
        settingsField("Primary backend", help: "Controls the active storage adapter used by the app.") {
          SerenityDropdownField(
            placeholder: "Primary backend",
            selection: $appState.settings.backendProfile,
            options: backendProfileDropdownOptions
          )
          .frame(maxWidth: compactLayout ? .infinity : 300, alignment: .leading)
        }

        statusBanner(
          backendValidation.message,
          systemImage: backendValidation.isAvailable ? "checkmark.circle.fill" : "exclamationmark.triangle.fill",
          tint: backendValidation.isAvailable ? .green : .orange
        )

        Divider()
          .overlay(SerenityPalette.thinBorder)

        settingsField("Edit configuration", help: "Select a backend profile, then update its connection details.") {
          SerenityDropdownField(
            placeholder: "Edit configuration",
            selection: $backendConfigProfile,
            options: backendProfileDropdownOptions
          )
          .frame(maxWidth: compactLayout ? .infinity : 300, alignment: .leading)
        }

        backendConfigurationEditor

        HStack(spacing: 10) {
          Button {
            Task {
              await appState.refreshActiveBackendValidation()
              await appState.refreshBackendDiagnostics()
            }
          } label: {
            Label("Validate active backend", systemImage: "checkmark.seal")
          }
          .buttonStyle(SerenitySecondaryButtonStyle())
          .hoverCursor(.pointingHand)

          backendSwitchStatus
        }
      }
    }
    .onAppear {
      loadStoredValuesIfNeeded()
    }
    .onChange(of: appState.settings.backendProfile) { _, newValue in
      Task {
        await appState.handleBackendProfileSelection(newValue)
        await appState.refreshBackendDiagnostics()
      }
    }
  }

  private var backendProfileDropdownOptions: [SerenityDropdownOption<BackendProfile>] {
    BackendProfile.allCases.map { profile in
      SerenityDropdownOption(
        value: profile,
        title: profile.title,
        subtitle: backendProfileSubtitle(profile),
        systemImage: backendProfileIcon(profile),
        tint: backendProfileTint(profile)
      )
    }
  }

  private var postgresSSLModeDropdownOptions: [SerenityDropdownOption<String>] {
    postgresSSLModes.map { mode in
      SerenityDropdownOption(
        value: mode,
        title: mode,
        subtitle: sslModeSubtitle(mode),
        systemImage: mode == "disable" ? "lock.open" : "lock.fill",
        tint: mode == "disable" ? .orange : .green
      )
    }
  }

  private var backendValidation: BackendProfileValidationState {
    appState.validationState(for: appState.settings.backendProfile)
  }

  private func backendProfileSubtitle(_ profile: BackendProfile) -> String {
    switch profile {
    case .sqliteLocal:
      return "Private storage on this device"
    case .serenityCloud:
      return "Sync through Serenity Cloud"
    case .externalPostgres:
      return "Use a custom PostgreSQL database"
    }
  }

  private func backendProfileIcon(_ profile: BackendProfile) -> String {
    switch profile {
    case .sqliteLocal:
      return "internaldrive"
    case .serenityCloud:
      return "cloud.fill"
    case .externalPostgres:
      return "server.rack"
    }
  }

  private func backendProfileTint(_ profile: BackendProfile) -> Color {
    switch profile {
    case .sqliteLocal:
      return SerenityPalette.accent
    case .serenityCloud:
      return .purple
    case .externalPostgres:
      return .orange
    }
  }

  private func sslModeSubtitle(_ mode: String) -> String {
    switch mode {
    case "disable":
      return "No encrypted transport"
    case "prefer":
      return "Use TLS when available"
    case "require":
      return "Require encrypted transport"
    case "verify-ca":
      return "Validate the certificate authority"
    case "verify-full":
      return "Validate CA and hostname"
    default:
      return "PostgreSQL SSL setting"
    }
  }

  @ViewBuilder
  private var backendConfigurationEditor: some View {
    switch backendConfigProfile {
    case .sqliteLocal:
      statusBanner(
        "SQLite local backend is ready with no additional setup.",
        systemImage: "checkmark.circle.fill",
        tint: .green
      )

    case .serenityCloud:
      VStack(alignment: .leading, spacing: 12) {
        Text("Serenity Cloud")
          .font(SerenityType.bodyMedium)
          .foregroundStyle(SerenityPalette.textPrimary)

        Text("Sign in under Settings > Auth, then use your signed-in session to configure cloud access automatically.")
          .font(SerenityType.caption)
          .foregroundStyle(SerenityPalette.textSecondary)
          .fixedSize(horizontal: false, vertical: true)

        settingsField("Base URL") {
          TextField("https://...", text: $cloudBaseURL)
            .textFieldStyle(.plain)
            .serenityInputField()
        }

        if hasAuthenticatedSession {
          statusBanner(
            "Signed-in session available for one-click cloud setup.",
            systemImage: "checkmark.circle.fill",
            tint: .green
          )
        } else {
          statusBanner(
            "Not signed in yet. Use Settings > Auth, or provide an access token manually.",
            systemImage: "exclamationmark.triangle.fill",
            tint: .orange
          )
        }

        settingsField("Access token") {
          SecureField("Access token", text: $cloudAccessToken)
            .textFieldStyle(.plain)
            .serenityInputField()
        }

        ViewThatFits(in: .horizontal) {
          HStack(spacing: 10) {
            serenityCloudActions
          }

          VStack(alignment: .leading, spacing: 10) {
            serenityCloudActions
          }
        }
      }

    case .externalPostgres:
      VStack(alignment: .leading, spacing: 12) {
        Text("External PostgreSQL")
          .font(SerenityType.bodyMedium)
          .foregroundStyle(SerenityPalette.textPrimary)

        settingsField("Host") {
          TextField("Host", text: $postgresHost)
            .textFieldStyle(.plain)
            .serenityInputField()
        }

        HStack(alignment: .top, spacing: 10) {
          settingsField("Port") {
            TextField("Port", text: $postgresPort)
              .textFieldStyle(.plain)
              .serenityInputField()
          }
          .frame(maxWidth: 140)

          settingsField("SSL mode") {
            SerenityDropdownField(
              placeholder: "SSL mode",
              selection: $postgresSSLMode,
              options: postgresSSLModeDropdownOptions
            )
            .frame(maxWidth: .infinity, alignment: .leading)
          }
        }

        settingsField("Database") {
          TextField("Database", text: $postgresDatabase)
            .textFieldStyle(.plain)
            .serenityInputField()
        }

        settingsField("Username") {
          TextField("Username", text: $postgresUsername)
            .textFieldStyle(.plain)
            .serenityInputField()
        }

        settingsField("Password") {
          SecureField("Password", text: $postgresPassword)
            .textFieldStyle(.plain)
            .serenityInputField()
        }

        ViewThatFits(in: .horizontal) {
          HStack(spacing: 10) {
            postgresConfigurationActions
          }

          VStack(alignment: .leading, spacing: 10) {
            postgresConfigurationActions
          }
        }
      }
    }
  }

  @ViewBuilder
  private var postgresConfigurationActions: some View {
    Button {
      Task {
        await appState.configureExternalPostgres(
          host: postgresHost,
          port: postgresPort,
          database: postgresDatabase,
          username: postgresUsername,
          password: postgresPassword,
          sslMode: postgresSSLMode
        )
        await appState.refreshBackendDiagnostics()
      }
    } label: {
      Label("Save PostgreSQL config", systemImage: "square.and.arrow.down")
    }
    .buttonStyle(SerenityPrimaryButtonStyle())
    .hoverCursor(.pointingHand)

    Button {
      Task {
        await appState.clearExternalPostgresConfiguration()
        postgresPassword = ""
        await appState.refreshBackendDiagnostics()
      }
    } label: {
      Label("Clear", systemImage: "xmark")
    }
    .buttonStyle(SerenitySecondaryButtonStyle())
    .hoverCursor(.pointingHand)
  }

  @ViewBuilder
  private var serenityCloudActions: some View {
    Button {
      Task {
        await appState.configureSerenityCloudFromSignedInSession(baseURLOverride: cloudBaseURL)
        cloudAccessToken = ""
        await appState.refreshBackendDiagnostics()
      }
    } label: {
      Label("Use signed-in session", systemImage: "person.crop.circle.badge.checkmark")
    }
    .buttonStyle(SerenityPrimaryButtonStyle())
    .disabled(!hasAuthenticatedSession)
    .hoverCursor(.pointingHand)

    Button {
      Task {
        await appState.configureSerenityCloud(baseURL: cloudBaseURL, accessToken: cloudAccessToken)
        await appState.refreshBackendDiagnostics()
      }
    } label: {
      Label("Save cloud config", systemImage: "square.and.arrow.down")
    }
    .buttonStyle(SerenitySecondaryButtonStyle())
    .hoverCursor(.pointingHand)

    Button {
      Task {
        await appState.clearSerenityCloudConfiguration()
        cloudAccessToken = ""
        await appState.refreshBackendDiagnostics()
      }
    } label: {
      Label("Clear", systemImage: "xmark")
    }
    .buttonStyle(SerenitySecondaryButtonStyle())
    .hoverCursor(.pointingHand)
  }

  @ViewBuilder
  private var backendSwitchStatus: some View {
    switch appState.backendSwitchState {
    case .idle:
      EmptyView()
    case .switching(let target):
      Label("Switching to \(target.title)...", systemImage: "arrow.triangle.2.circlepath")
        .font(SerenityType.caption)
    case .succeeded(let message):
      Text(message)
        .font(SerenityType.caption)
        .foregroundStyle(SerenityPalette.routineAccent)
    case .failed(let message):
      Text(message)
        .font(SerenityType.caption)
        .foregroundStyle(.red)
    }
  }

  private var hasAuthenticatedSession: Bool {
    if case .authenticated = appState.authSessionState {
      return true
    }

    return false
  }

  private func loadStoredValuesIfNeeded() {
    guard !loadedStoredValues else { return }
    loadedStoredValues = true

    let existingCloudBaseURL = appState.cloudBaseURLForSettings()
    if !existingCloudBaseURL.isEmpty {
      cloudBaseURL = existingCloudBaseURL
    } else if let oauthConfiguration = appState.oauthConfigurationForSettings() {
      cloudBaseURL = oauthConfiguration.baseURL.absoluteString
    }

    backendConfigProfile = appState.settings.backendProfile

    if let diagnostics = appState.externalPostgresDiagnosticsForSettings() {
      postgresHost = diagnostics.host
      postgresPort = String(diagnostics.port)
      postgresDatabase = diagnostics.database
      postgresUsername = diagnostics.username
      postgresSSLMode = diagnostics.sslMode
    }
  }

  private func settingsPanel<Content: View>(
    title: String,
    subtitle: String,
    systemImage: String,
    tint: Color,
    @ViewBuilder content: () -> Content
  ) -> some View {
    VStack(alignment: .leading, spacing: 16) {
      HStack(alignment: .center, spacing: 12) {
        Image(systemName: systemImage)
          .font(SerenityType.scaledSystem(size: 15, weight: .semibold))
          .foregroundStyle(tint)
          .frame(width: 34, height: 34)
          .background(tint.opacity(0.12), in: RoundedRectangle(cornerRadius: 10, style: .continuous))
          .overlay(
            RoundedRectangle(cornerRadius: 10, style: .continuous)
              .stroke(tint.opacity(0.16), lineWidth: 1)
          )

        VStack(alignment: .leading, spacing: 2) {
          Text(title)
            .font(SerenityType.sectionTitle)
            .foregroundStyle(SerenityPalette.textPrimary)
          Text(subtitle)
            .font(SerenityType.caption)
            .foregroundStyle(SerenityPalette.textSecondary)
        }

        Spacer(minLength: 0)
      }

      content()
    }
    .padding(16)
    .frame(maxWidth: .infinity, alignment: .topLeading)
    .background(SerenityPalette.panelBackground, in: RoundedRectangle(cornerRadius: 14, style: .continuous))
    .overlay(
      RoundedRectangle(cornerRadius: 14, style: .continuous)
        .stroke(SerenityPalette.border, lineWidth: 1)
    )
  }

  private func settingsField<Content: View>(
    _ label: String,
    help: String? = nil,
    @ViewBuilder content: () -> Content
  ) -> some View {
    VStack(alignment: .leading, spacing: 7) {
      Text(label)
        .font(SerenityType.caption)
        .foregroundStyle(SerenityPalette.textSecondary)

      content()

      if let help {
        Text(help)
          .font(SerenityType.caption)
          .foregroundStyle(SerenityPalette.textSecondary)
          .fixedSize(horizontal: false, vertical: true)
      }
    }
  }

  private func statusBanner(_ message: String, systemImage: String, tint: Color) -> some View {
    HStack(alignment: .top, spacing: 9) {
      Image(systemName: systemImage)
        .font(SerenityType.scaledSystem(size: 12, weight: .semibold))
        .foregroundStyle(tint)
        .frame(width: 16)

      Text(message)
        .font(SerenityType.caption)
        .foregroundStyle(SerenityPalette.textSecondary)
        .fixedSize(horizontal: false, vertical: true)

      Spacer(minLength: 0)
    }
    .padding(.horizontal, 12)
    .padding(.vertical, 10)
    .background(tint.opacity(0.10), in: RoundedRectangle(cornerRadius: 10, style: .continuous))
    .overlay(
      RoundedRectangle(cornerRadius: 10, style: .continuous)
        .stroke(tint.opacity(0.24), lineWidth: 1)
    )
  }
}

private struct SettingsSectionView: View {
  @AppStorage(VoiceTranscriptionSettings.modelKey) private var voiceModel = VoiceTranscriptionModel.gpt4oTranscribe.rawValue
  @AppStorage(VoiceTranscriptionSettings.vocabularyKey) private var voiceVocabulary = ""
  @AppStorage(VoiceTranscriptionSettings.sourceKey) private var voiceSource = ""
  @State private var voiceTestsRunning: Set<String> = []
  @EnvironmentObject private var appState: AppState
  @Environment(\.serenityCompactLayout) private var compactLayout
  #if os(macOS)
  @ObservedObject private var claudeBridge = ClaudeBridgeController.shared
  #endif
  @State private var authorizationCode = ""
  @State private var oauthBaseURL = ""
  @State private var oauthClientID = ""
  @State private var oauthRedirectURI = ""
  @State private var cloudBaseURL = ""
  @State private var cloudAccessToken = ""
  @State private var postgresHost = ""
  @State private var postgresPort = "5432"
  @State private var postgresDatabase = ""
  @State private var postgresUsername = ""
  @State private var postgresPassword = ""
  @State private var postgresSSLMode = "require"
  @State private var localLockPassword = ""
  @State private var localLockConfirmPassword = ""
  @State private var unlockPassword = ""
  @State private var backendConfigProfile: BackendProfile = .serenityCloud
  @State private var localLockFormError: String?
  @State private var oauthConfigurationError: String?
  @State private var loadedStoredSettingsValues = false
  @State private var newCredentialProvider: AICredentialProvider = .openai
  @State private var newCredentialName = ""
  @State private var newCredentialAPIKey = ""
  @State private var newCredentialModel = ""
  @State private var newCredentialDomain = ""
  @State private var keyVerification: KeyVerificationState = .idle
  @State private var selectedTab: SettingsTab = .appearance

  private enum KeyVerificationState: Equatable {
    case idle
    case validating
    case valid(models: [String])
    case invalid(message: String)
  }

  private let postgresSSLModes = ["disable", "prefer", "require", "verify-ca", "verify-full"]

  var body: some View {
    VStack(alignment: .leading, spacing: compactLayout ? 14 : 18) {
      if compactLayout {
        // The icon-over-label strip cost a phone ~70pt; three tabs fit a segmented control.
        Picker("Settings section", selection: $selectedTab) {
          ForEach(SettingsTab.allCases) { tab in
            Text(tab.title).tag(tab)
          }
        }
        .pickerStyle(.segmented)
      } else {
        settingsTabBar
      }
      selectedPanel
        .frame(maxWidth: .infinity, alignment: .topLeading)
    }
    .onAppear {
      loadStoredSettingsValuesIfNeeded()
      consumePendingSettingsTab()
    }
    .onChange(of: appState.pendingSettingsTab) { _, _ in
      consumePendingSettingsTab()
    }
  }

  private func consumePendingSettingsTab() {
    guard let tab = appState.pendingSettingsTab else { return }
    if SettingsTab.allCases.contains(tab) {
      selectedTab = tab
    }
    appState.pendingSettingsTab = nil
  }

  private var settingsTabBar: some View {
    ScrollView(.horizontal, showsIndicators: false) {
      HStack(spacing: 4) {
        ForEach(SettingsTab.allCases) { tab in
          let selected = selectedTab == tab
          Button {
            selectedTab = tab
          } label: {
            HStack(spacing: 6) {
              Text(tab.title)
              if let dotColor = warningDot(for: tab) {
                Circle()
                  .fill(dotColor)
                  .frame(width: 6, height: 6)
                  .accessibilityLabel("Needs attention")
              }
            }
            .font(SerenityType.scaledSystem(size: 13, weight: selected ? .semibold : .medium))
            .foregroundStyle(selected ? SerenityPalette.textOnInteractiveSurface : SerenityPalette.textSecondary)
            .padding(.horizontal, 14)
            .frame(height: 34)
            .background(selected ? SerenityPalette.activeItemBackground : Color.clear, in: RoundedRectangle(cornerRadius: 9, style: .continuous))
            .contentShape(RoundedRectangle(cornerRadius: 9, style: .continuous))
          }
          .buttonStyle(.plain)
          .hoverCursor(.pointingHand)
          .accessibilityAddTraits(selected ? .isSelected : [])
        }
      }
      .padding(4)
      .background(SerenityPalette.panelBackground, in: RoundedRectangle(cornerRadius: 12, style: .continuous))
      .overlay(RoundedRectangle(cornerRadius: 12, style: .continuous).stroke(SerenityPalette.thinBorder, lineWidth: 1))
      .padding(1)
    }
  }

  private func warningDot(for tab: SettingsTab) -> Color? {
    switch tab {
    case .aiProvider:
      return hasEnabledCredential ? nil : .orange
    case .backend:
      return backendValidation.isAvailable ? nil : .orange
    default:
      return nil
    }
  }

  @ViewBuilder
  private var selectedPanel: some View {
    switch selectedTab {
    case .appearance:
      VStack(alignment: .leading, spacing: 18) {
        yourDayPanel
        appearancePanel
      }
    case .nudges:
      NudgeSettingsView()
    case .aiProvider:
      ScrollViewReader { proxy in
        VStack(alignment: .leading, spacing: 18) {
          aiProviderPanel
          voiceTranscriptionPanel {
            newCredentialProvider = .openai
            withAnimation(.easeOut(duration: 0.25)) { proxy.scrollTo(Self.addKeyAnchor, anchor: .top) }
          }
          weeklyReviewPanel
        }
      }
    case .costCenter:
      CostCenterSectionView()
    case .backend:
      backendPanel
    case .auth:
      authPanel
    case .appLock:
      appLockPanel
    case .database:
      DatabaseSectionView()
    case .diagnostics:
      diagnosticsPanel
    case .claude:
      #if os(macOS)
      claudePanel
      #else
      EmptyView()
      #endif
    }
  }

  #if os(macOS)
  private var claudePanel: some View {
    ClaudeBridgeSettingsContent(settings: claudeBridge.settings, status: claudeBridge.status, socketPath: claudeBridge.socketPath)
  }
  #endif

  private var backendProfileDropdownOptions: [SerenityDropdownOption<BackendProfile>] {
    BackendProfile.allCases.map { profile in
      SerenityDropdownOption(
        value: profile,
        title: profile.title,
        subtitle: backendProfileSubtitle(profile),
        systemImage: backendProfileIcon(profile),
        tint: backendProfileTint(profile)
      )
    }
  }

  private var postgresSSLModeDropdownOptions: [SerenityDropdownOption<String>] {
    postgresSSLModes.map { mode in
      SerenityDropdownOption(
        value: mode,
        title: mode,
        subtitle: sslModeSubtitle(mode),
        systemImage: mode == "disable" ? "lock.open" : "lock.fill",
        tint: mode == "disable" ? .orange : .green
      )
    }
  }

  private var yourDayPanel: some View {
    settingsPanel(
      title: "Your day",
      subtitle: "Today adapts to these times. They follow you to your other devices.",
      systemImage: "sun.horizon",
      tint: SerenityPalette.accent
    ) {
      VStack(alignment: .leading, spacing: 16) {
        VStack(spacing: 0) {
          dayTimeRow("When does your day start?", edge: .start)
          Divider().overlay(SerenityPalette.thinBorder)
          dayTimeRow("When does your day end?", edge: .end)
        }
        .background(SerenityPalette.innerCardBackground, in: RoundedRectangle(cornerRadius: 12, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: 12, style: .continuous).stroke(SerenityPalette.thinBorder, lineWidth: 1))

        VStack(alignment: .leading, spacing: 10) {
          ForEach(Array(appState.dayHours.summary().enumerated()), id: \.offset) { _, line in
            let when = Text(line.when)
              .font(SerenityType.scaledSystem(size: 13, weight: .semibold))
              .foregroundStyle(SerenityPalette.textPrimary)
            let what = Text(line.what)
              .font(SerenityType.scaledSystem(size: 13))
              .foregroundStyle(SerenityPalette.textSecondary)
              .fixedSize(horizontal: false, vertical: true)
            if compactLayout {
              VStack(alignment: .leading, spacing: 2) { when; what }
            } else {
              HStack(alignment: .firstTextBaseline, spacing: 12) {
                when.frame(width: 150, alignment: .leading)
                what
              }
            }
          }
        }
      }
    }
  }

  private func dayTimeRow(_ title: String, edge: DayHours.Edge) -> some View {
    let hours = appState.dayHours
    return HStack(spacing: 16) {
      Text(title)
        .font(SerenityType.body.weight(.medium))
      Spacer(minLength: 12)
      ClockTimePicker(
        label: title,
        time: Binding(
          get: { edge == .start ? hours.start : hours.end },
          set: { picked in
            appState.setDayHours(DayHours.corrected(
              start: edge == .start ? picked : appState.dayHours.start,
              end: edge == .end ? picked : appState.dayHours.end,
              editing: edge
            ))
          }
        )
      )
    }
    .padding(.horizontal, compactLayout ? 14 : 18)
    .padding(.vertical, compactLayout ? 10 : 12)
  }

  private var appearancePanel: some View {
    settingsPanel(
      title: "Appearance",
      subtitle: "Workspace presentation",
      systemImage: "paintpalette",
      tint: SerenityPalette.accent
    ) {
      settingsField("Theme", help: "System follows your Mac or iPhone and uses Midnight when it is dark. True Black uses pure black for OLED screens.") {
        Picker(
          "Theme",
          selection: Binding(
            get: { appState.themePreference },
            set: { appState.setThemePreference($0) }
          )
        ) {
          ForEach(AppThemePreference.allCases) { preference in
            Text(preference.title).tag(preference)
          }
        }
        .labelsHidden()
        .pickerStyle(.segmented)
        .frame(maxWidth: 360)
      }

      settingsField("Due reminders", help: "Notify you when a task falls due. Tasks without a time are reminded at 9am.") {
        VStack(alignment: .leading, spacing: 12) {
          Toggle(
            "Notify me when a task is due",
            isOn: Binding(
              get: { appState.notificationsEnabled },
              set: { enabled in
                Task { await appState.setNotificationsEnabled(enabled) }
              }
            )
          )
          .serenitySwitch()

          if appState.notificationsEnabled {
            Picker(
              "Remind me",
              selection: Binding(
                get: { appState.notificationLeadMinutes },
                set: { appState.setNotificationLeadMinutes($0) }
              )
            ) {
              Text("At the due time").tag(0)
              Text("5 minutes before").tag(5)
              Text("15 minutes before").tag(15)
              Text("1 hour before").tag(60)
            }
            .labelsHidden()
            .pickerStyle(.menu)
            .frame(maxWidth: 240, alignment: .leading)
          }
        }
      }

      settingsField("Credits", help: nil) {
        VStack(alignment: .leading, spacing: 6) {
          ForEach([
            (ExerciseLibrary.dataCredit, ExerciseLibrary.dataLicenceURL),
            (ExerciseLibrary.credit, ExerciseLibrary.licenceURL),
            (ExerciseLibrary.muscleMapCredit, ExerciseLibrary.muscleMapLicenceURL),
          ], id: \.0) { line, url in
            HStack(spacing: 6) {
              Text(line)
                .font(SerenityType.body)
                .foregroundStyle(SerenityPalette.textSecondary)
              Link("Licence", destination: url)
                .font(SerenityType.body)
            }
          }
        }
      }
    }
  }

  private static let addKeyAnchor = "settings.addKey"

  #if os(macOS)
  private static let thisDevice = "this Mac"
  #else
  private static let thisDevice = "this iPhone"
  #endif

  private func voiceTranscriptionPanel(addKey: @escaping () -> Void) -> some View {
    let source = VoiceTranscriptionSource.resolve(stored: voiceSource, credentials: appState.aiCredentials)
    let keys = VoiceTranscriptionSource.transcribingKeys(in: appState.aiCredentials)
    let chosenKey: AICredentialEntity? = {
      guard case .key(let id) = source else { return nil }
      return keys.first { $0.id == id }
    }()
    let model = VoiceTranscriptionModel(rawValue: voiceModel) ?? .gpt4oTranscribe
    let hasOpenAIKey = appState.aiCredentials.contains { $0.provider == .openai }

    return VStack(alignment: .leading, spacing: 22) {
      voiceHeader(
        chosenKey: chosenKey,
        status: chosenKey.map { VoiceTranscriptionSettings.testStatus(credentialID: $0.id, model: model) } ?? .notTested
      )

      VStack(alignment: .leading, spacing: 10) {
        Text("Transcribe with")
          .font(SerenityType.scaledSystem(size: 13, weight: .semibold))
          .foregroundStyle(SerenityPalette.textSecondary)
        VStack(spacing: 0) {
          ForEach(Array(keys.enumerated()), id: \.element.id) { index, credential in
            if index > 0 { voiceRowDivider }
            voiceKeyRow(credential, selected: chosenKey?.id == credential.id, model: model)
          }
          if !hasOpenAIKey {
            if !keys.isEmpty { voiceRowDivider }
            voiceAddOpenAIRow(addKey: addKey)
          }
          if !keys.isEmpty || !hasOpenAIKey { voiceRowDivider }
          voiceSourceRow(
            title: "Apple dictation",
            detail: "On \(Self.thisDevice). Always the fallback if the service can't be reached.",
            selected: chosenKey == nil
          ) {
            voiceSource = VoiceTranscriptionSource.appleDictation.storedValue
          }
        }
        .clipShape(RoundedRectangle(cornerRadius: 12, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: 12, style: .continuous).stroke(SerenityPalette.thinBorder, lineWidth: 1))
      }

      if chosenKey != nil {
        voiceModelRow(model)
      }

      VStack(alignment: .leading, spacing: 8) {
        Text("Words it should know")
          .font(SerenityType.scaledSystem(size: 13, weight: .semibold))
          .foregroundStyle(SerenityPalette.textSecondary)
        VoiceVocabularyField(vocabulary: $voiceVocabulary)
      }

      Text(voicePrivacySentence(chosenKey: chosenKey))
        .font(SerenityType.scaledSystem(size: 13))
        .foregroundStyle(SerenityPalette.textSecondary)
        .fixedSize(horizontal: false, vertical: true)
        .padding(.top, 18)
        .frame(maxWidth: .infinity, alignment: .leading)
        .overlay(alignment: .top) { Divider().overlay(SerenityPalette.thinBorder) }
    }
    .padding(16)
    .frame(maxWidth: .infinity, alignment: .topLeading)
    .background(SerenityPalette.panelBackground, in: RoundedRectangle(cornerRadius: 14, style: .continuous))
    .overlay(RoundedRectangle(cornerRadius: 14, style: .continuous).stroke(SerenityPalette.border, lineWidth: 1))
  }

  private func voiceHeader(chosenKey: AICredentialEntity?, status: VoiceKeyTestStatus) -> some View {
    let tint = SerenityPalette.accent
    return HStack(alignment: .center, spacing: 12) {
      Image(systemName: "mic")
        .font(SerenityType.scaledSystem(size: 15, weight: .semibold))
        .foregroundStyle(tint)
        .frame(width: 34, height: 34)
        .background(tint.opacity(0.12), in: RoundedRectangle(cornerRadius: 10, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: 10, style: .continuous).stroke(tint.opacity(0.16), lineWidth: 1))

      VStack(alignment: .leading, spacing: 2) {
        Text("Voice transcription")
          .font(SerenityType.sectionTitle)
          .foregroundStyle(SerenityPalette.textPrimary)
        if let chosenKey {
          // Green only once the chosen key and model have passed a test.
          let failed: Bool = { if case .failed = status { return true }; return false }()
          let lineTint = status == .ready ? SerenityPalette.routineAccent : (failed ? SerenityPalette.attention : SerenityPalette.textSecondary)
          HStack(spacing: 7) {
            Circle().fill(lineTint).frame(width: 8, height: 8)
            Text(failed ? "Last test failed · Apple dictation is the fallback" : "Transcribing with \(chosenKey.name)")
          }
          .font(SerenityType.scaledSystem(size: 13))
          .foregroundStyle(lineTint)
        } else {
          Text("Using Apple dictation on \(Self.thisDevice)")
            .font(SerenityType.scaledSystem(size: 13))
            .foregroundStyle(SerenityPalette.textSecondary)
        }
      }
      Spacer(minLength: 0)
    }
  }

  private var voiceRowDivider: some View {
    Divider().overlay(SerenityPalette.thinBorder)
  }

  private func voiceKeyRow(_ credential: AICredentialEntity, selected: Bool, model: VoiceTranscriptionModel) -> some View {
    let status = voiceTestsRunning.contains(credential.id)
      ? VoiceKeyTestStatus.testing
      : VoiceTranscriptionSettings.testStatus(credentialID: credential.id, model: model)
    let kind = credential.provider == .custom
      ? "Custom domain key · \(credentialProviderCaption(credential))"
      : "OpenAI key"
    let failure: String? = { if case .failed(let reason) = status { return reason }; return nil }()
    return voiceSourceRow(title: credential.name, detail: kind, note: failure, selected: selected) {
      voiceSource = VoiceTranscriptionSource.key(id: credential.id).storedValue
    } trailing: {
      HStack(spacing: 10) {
        voiceTestChip(status)
        Button("Test") { runVoiceTest(credential, model: model) }
          .buttonStyle(SerenitySecondaryButtonStyle())
          .hoverCursor(.pointingHand)
          .disabled(status == .testing)
          .accessibilityLabel("Test \(credential.name) with \(model.rawValue)")
      }
    }
  }

  private func voiceAddOpenAIRow(addKey: @escaping () -> Void) -> some View {
    HStack(spacing: 12) {
      voiceRadio(selected: false)
        .opacity(0.4)
      VStack(alignment: .leading, spacing: 2) {
        Text("OpenAI")
          .font(SerenityType.body.weight(.semibold))
          .foregroundStyle(SerenityPalette.textPrimary)
        Text("No key saved")
          .font(SerenityType.scaledSystem(size: 13))
          .foregroundStyle(SerenityPalette.textSecondary)
      }
      Spacer(minLength: 8)
      Button("Add key", action: addKey)
        .buttonStyle(.plain)
        .font(SerenityType.scaledSystem(size: 13, weight: .semibold))
        .foregroundStyle(SerenityPalette.accent)
        .frame(minWidth: 44, minHeight: SerenityTouchMetrics.minimumTarget)
        .contentShape(Rectangle())
        .hoverCursor(.pointingHand)
    }
    .padding(.horizontal, 14)
    .padding(.vertical, 8)
  }

  private func voiceSourceRow(
    title: String,
    detail: String,
    note: String? = nil,
    selected: Bool,
    select: @escaping () -> Void
  ) -> some View {
    voiceSourceRow(title: title, detail: detail, note: note, selected: selected, select: select) { EmptyView() }
  }

  private func voiceSourceRow<Trailing: View>(
    title: String,
    detail: String,
    note: String? = nil,
    selected: Bool,
    select: @escaping () -> Void,
    @ViewBuilder trailing: () -> Trailing
  ) -> some View {
    // On a phone the chip and Test drop under the name so the key's domain isn't squeezed.
    let layout = compactLayout ? AnyLayout(VStackLayout(alignment: .leading, spacing: 4)) : AnyLayout(HStackLayout(spacing: 12))
    return layout {
      Button(action: select) {
        HStack(spacing: 12) {
          voiceRadio(selected: selected)
          VStack(alignment: .leading, spacing: 2) {
            Text(title)
              .font(SerenityType.body.weight(.semibold))
              .foregroundStyle(SerenityPalette.textPrimary)
            Text(detail)
              .font(SerenityType.scaledSystem(size: 13))
              .foregroundStyle(SerenityPalette.textSecondary)
              .fixedSize(horizontal: false, vertical: true)
            if let note {
              Text(note)
                .font(SerenityType.scaledSystem(size: 12))
                .foregroundStyle(.red.opacity(0.85))
                .lineLimit(3)
                .fixedSize(horizontal: false, vertical: true)
            }
          }
          .multilineTextAlignment(.leading)
          Spacer(minLength: 0)
        }
        .frame(minHeight: SerenityTouchMetrics.minimumTarget)
        .contentShape(Rectangle())
      }
      .buttonStyle(.plain)
      .hoverCursor(.pointingHand)
      .accessibilityAddTraits(selected ? [.isSelected] : [])
      trailing()
        .padding(.leading, compactLayout ? SerenityType.scaledSize(18) + 12 : 0)
    }
    .padding(.horizontal, 14)
    .padding(.vertical, 8)
    .background(selected ? SerenityPalette.accent.opacity(0.07) : Color.clear)
  }

  private func voiceRadio(selected: Bool) -> some View {
    Circle()
      .strokeBorder(selected ? SerenityPalette.accent : SerenityPalette.textSecondary.opacity(0.7), lineWidth: selected ? 5 : 1.5)
      .frame(width: SerenityType.scaledSize(18), height: SerenityType.scaledSize(18))
  }

  @ViewBuilder
  private func voiceTestChip(_ status: VoiceKeyTestStatus) -> some View {
    switch status {
    case .notTested:
      voiceChip("Not tested", tint: SerenityPalette.textSecondary)
    case .testing:
      ProgressView().controlSize(.small)
    case .ready:
      voiceChip("Ready", tint: SerenityPalette.routineAccent)
    case .failed:
      voiceChip("Failed", tint: .red)
    }
  }

  private func voiceChip(_ text: String, tint: Color) -> some View {
    Text(text)
      .font(SerenityType.scaledSystem(size: 12, weight: .semibold))
      .foregroundStyle(tint)
      .padding(.horizontal, 9)
      .padding(.vertical, 4)
      .background(tint.opacity(0.12), in: RoundedRectangle(cornerRadius: 8, style: .continuous))
      .fixedSize()
  }

  private func runVoiceTest(_ credential: AICredentialEntity, model: VoiceTranscriptionModel) {
    voiceTestsRunning.insert(credential.id)
    Task {
      var failure: String?
      do {
        try await appState.testVoiceTranscription(credentialID: credential.id, model: model)
      } catch {
        failure = (error as? LocalizedError)?.errorDescription ?? error.localizedDescription
      }
      VoiceTranscriptionSettings.recordTest(credentialID: credential.id, model: model, failure: failure)
      voiceTestsRunning.remove(credential.id)
    }
  }

  private func voiceModelRow(_ model: VoiceTranscriptionModel) -> some View {
    let label = Text("Model")
      .font(SerenityType.scaledSystem(size: 13, weight: .semibold))
      .foregroundStyle(SerenityPalette.textSecondary)
    let picker = SerenityDropdownField(
      placeholder: Self.voiceModelTitle(model),
      selection: Binding(get: { model }, set: { voiceModel = $0.rawValue }),
      options: VoiceTranscriptionModel.allCases.map { option in
        SerenityDropdownOption(value: option, title: "\(Self.voiceModelTitle(option)) · \(option.rawValue)")
      }
    )
    let price = Text(String(format: "$%.3f / min", model.usdPerMinute))
      .font(SerenityType.scaledSystem(size: 13))
      .foregroundStyle(SerenityPalette.textSecondary)
      .fixedSize()
    return ViewThatFits(in: .horizontal) {
      HStack(spacing: 12) {
        label.frame(width: 150, alignment: .leading)
        picker.frame(minWidth: 280)
        price
      }
      VStack(alignment: .leading, spacing: 8) {
        label
        HStack(spacing: 12) {
          picker
          price
        }
      }
    }
  }

  private func voicePrivacySentence(chosenKey: AICredentialEntity?) -> String {
    let sorting: String = {
      guard let sorter = AppState.preferredCredential(in: appState.aiCredentials, activeProvider: appState.aiSettings.activeProvider) else {
        return "With no AI key, Serenity sorts the transcript into tasks and notes on \(Self.thisDevice)."
      }
      let name = sorter.provider == .custom ? sorter.name : providerTitle(sorter.provider)
      return "Sorting the transcript into tasks and notes uses \(name), your active provider."
    }()
    guard let chosenKey else {
      return "Recordings stay on \(Self.thisDevice) and are deleted straight after. \(sorting)"
    }
    return "Recordings go to \(chosenKey.name) and are deleted from \(Self.thisDevice) straight after. \(sorting)"
  }

  private static func voiceModelTitle(_ model: VoiceTranscriptionModel) -> String {
    switch model {
    case .gpt4oTranscribe: return "Most accurate"
    case .gpt4oMiniTranscribe: return "Faster and cheaper"
    case .whisper: return "Whisper"
    }
  }

  private var weeklyReviewPanel: some View {
    settingsPanel(
      title: "Weekly review",
      subtitle: appState.reviewUsesJournal ? "Uses your journal" : "Leaves your journal out",
      systemImage: "calendar.badge.checkmark",
      tint: SerenityPalette.accent
    ) {
      VStack(alignment: .leading, spacing: 7) {
        Toggle("Use journal in weekly reviews", isOn: $appState.reviewUsesJournal)
          .serenitySwitch()
        Text("Off by default, and set on each device. When on, mood, tags, titles and text from your journal can shape and be quoted in findings, and go to your AI provider with the rest of the week.")
          .font(SerenityType.caption)
          .foregroundStyle(SerenityPalette.textSecondary)
          .fixedSize(horizontal: false, vertical: true)
      }
    }
  }

  private var aiProviderPanel: some View {
    aiProviderPanelContent
      .task { await appState.refreshStaleAICredentialModels() }
  }

  private var aiProviderPanelContent: some View {
    settingsPanel(
      title: "AI Provider",
      subtitle: credentialStatusText,
      systemImage: "key.horizontal.fill",
      tint: hasEnabledCredential ? .green : .orange
    ) {
      VStack(alignment: .leading, spacing: 20) {
        statusBanner(
          hasEnabledCredential
            ? "An enabled provider key is configured."
            : "Add and enable a provider key to use AI features.",
          systemImage: hasEnabledCredential ? "checkmark.circle.fill" : "exclamationmark.triangle.fill",
          tint: hasEnabledCredential ? .green : .orange
        )

        if !appState.aiCredentials.isEmpty {
          configuredKeysSection
        }

        addCredentialSection
          .id(Self.addKeyAnchor)
      }
    }
  }

  private var configuredKeysSection: some View {
    VStack(alignment: .leading, spacing: 12) {
      HStack(alignment: .firstTextBaseline) {
        Text("Configured keys")
          .font(SerenityType.sectionTitle)
          .foregroundStyle(SerenityPalette.textPrimary)
        Spacer()
        Text("\(appState.aiCredentials.count) total")
          .font(SerenityType.caption)
          .foregroundStyle(SerenityPalette.textSecondary)
      }

      VStack(alignment: .leading, spacing: 10) {
        ForEach(appState.aiCredentials) { credential in
          credentialRow(credential)
        }
      }
    }
  }

  private var addCredentialSection: some View {
    VStack(alignment: .leading, spacing: 16) {
      Text(appState.aiCredentials.isEmpty ? "Add a provider key" : "Add another key")
        .font(SerenityType.sectionTitle)
        .foregroundStyle(SerenityPalette.textPrimary)

      settingsField("Provider") {
        providerPickerRow
      }

      if newCredentialProvider == .custom {
        settingsField(
          "Domain",
          help: "Any service that speaks the OpenAI API. Serenity calls /v1/models and /v1/chat/completions under it."
        ) {
          TextField("https://example.com/llm/", text: $newCredentialDomain)
            .textFieldStyle(.plain)
            .serenityInputField()
            .frame(maxWidth: 520)
        }
      }

      settingsField("API key", help: "Stored securely in the system Keychain.") {
        HStack(spacing: 10) {
          SecureField("sk-…", text: $newCredentialAPIKey)
            .textFieldStyle(.plain)
            .serenityInputField()
            .frame(maxWidth: 520)

          Button {
            Task { await runKeyVerification() }
          } label: {
            switch keyVerification {
            case .validating:
              HStack(spacing: 6) {
                ProgressView().controlSize(.small)
                Text("Verifying…")
              }
            default:
              Label("Verify", systemImage: "checkmark.shield")
            }
          }
          .buttonStyle(SerenitySecondaryButtonStyle())
          .hoverCursor(.pointingHand)
          .disabled(
            newCredentialAPIKey.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
              || keyVerification == .validating
              || isMissingCustomDomain
          )
        }

        keyVerificationStatusView
      }

      HStack(alignment: .top, spacing: 18) {
        settingsField("Model (optional)") {
          SerenityDropdownField(
            placeholder: "Default",
            selection: $newCredentialModel,
            options: addFormModelOptions,
            searchable: true
          )
          .frame(maxWidth: 280, alignment: .leading)
        }

        settingsField("Label (optional)") {
          TextField(providerTitle(newCredentialProvider), text: $newCredentialName)
            .textFieldStyle(.plain)
            .serenityInputField()
            .frame(maxWidth: 260)
        }

        Spacer(minLength: 0)
      }

      HStack {
        Spacer()
        Button {
          Task {
            let trimmed = newCredentialName.trimmingCharacters(in: .whitespacesAndNewlines)
            let finalName = trimmed.isEmpty ? providerTitle(newCredentialProvider) : trimmed
            let verifiedModels: [String]? = {
              if case .valid(let models) = keyVerification, !models.isEmpty {
                return models
              }
              return nil
            }()
            await appState.addAICredential(
              provider: newCredentialProvider,
              name: finalName,
              apiKey: newCredentialAPIKey,
              modelPreference: newCredentialModel.isEmpty ? nil : newCredentialModel,
              availableModels: verifiedModels,
              baseURL: newCredentialDomain
            )
            newCredentialName = ""
            newCredentialAPIKey = ""
            newCredentialModel = ""
            newCredentialDomain = ""
            keyVerification = .idle
          }
        } label: {
          Label("Save provider key", systemImage: "plus")
        }
        .buttonStyle(SerenityPrimaryButtonStyle())
        .hoverCursor(.pointingHand)
        .disabled(
          newCredentialAPIKey.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
            || keyVerification == .validating
            || isMissingCustomDomain
        )
      }
    }
    .padding(18)
    .background(SerenityPalette.innerCardBackground, in: RoundedRectangle(cornerRadius: 12, style: .continuous))
    .overlay(
      RoundedRectangle(cornerRadius: 12, style: .continuous)
        .stroke(SerenityPalette.thinBorder, lineWidth: 1)
    )
    .onChange(of: newCredentialProvider) { _, _ in keyVerification = .idle }
    .onChange(of: newCredentialAPIKey) { _, _ in
      if keyVerification != .validating { keyVerification = .idle }
    }
    .onChange(of: newCredentialDomain) { _, _ in
      if keyVerification != .validating { keyVerification = .idle }
    }
  }

  private var isMissingCustomDomain: Bool {
    newCredentialProvider == .custom
      && newCredentialDomain.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
  }

  @ViewBuilder
  private var keyVerificationStatusView: some View {
    switch keyVerification {
    case .idle:
      EmptyView()
    case .validating:
      HStack(spacing: 6) {
        ProgressView().controlSize(.small)
        Text("Validating key…")
          .font(SerenityType.caption)
          .foregroundStyle(SerenityPalette.textSecondary)
      }
    case .valid(let models):
      HStack(spacing: 6) {
        Image(systemName: "checkmark.circle.fill")
          .foregroundStyle(.green)
        Text("Key valid · \(models.count) model\(models.count == 1 ? "" : "s") available")
          .font(SerenityType.caption)
          .foregroundStyle(SerenityPalette.textSecondary)
      }
    case .invalid(let message):
      HStack(spacing: 6) {
        Image(systemName: "exclamationmark.circle.fill")
          .foregroundStyle(.red)
        Text(message)
          .font(SerenityType.caption)
          .foregroundStyle(SerenityPalette.textSecondary)
          .lineLimit(2)
          .fixedSize(horizontal: false, vertical: true)
      }
    }
  }

  private var addFormModelOptions: [SerenityDropdownOption<String>] {
    if case .valid(let models) = keyVerification, !models.isEmpty {
      return [
        SerenityDropdownOption(
          value: "",
          title: "Default",
          subtitle: "Use Serenity's recommended model",
          systemImage: "sparkles",
          tint: SerenityPalette.accent
        )
      ] + models.map { model in
        SerenityDropdownOption(
          value: model,
          title: model,
          systemImage: "cpu",
          tint: providerTint(newCredentialProvider)
        )
      }
    }
    return modelDropdownOptions(for: newCredentialProvider)
  }

  private func runKeyVerification() async {
    let trimmed = newCredentialAPIKey.trimmingCharacters(in: .whitespacesAndNewlines)
    guard !trimmed.isEmpty else { return }
    keyVerification = .validating
    do {
      let models = try await appState.validateAICredentialKey(
        provider: newCredentialProvider,
        apiKey: trimmed,
        baseURL: newCredentialDomain
      )
      keyVerification = .valid(models: models)
    } catch {
      let message = (error as? LocalizedError)?.errorDescription ?? error.localizedDescription
      keyVerification = .invalid(message: message)
    }
  }

  /// One row where five cards fit; on a phone they wrap into three columns instead of
  /// widening the whole page past the screen edge.
  private var providerPickerRow: some View {
    ViewThatFits(in: .horizontal) {
      HStack(spacing: 10) {
        ForEach(providerOptions, id: \.self) { provider in
          providerPickerCard(provider)
        }
      }
      LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: 10), count: 3), spacing: 10) {
        ForEach(providerOptions, id: \.self) { provider in
          providerPickerCard(provider)
        }
      }
    }
  }

  private func providerPickerCard(_ provider: AICredentialProvider) -> some View {
    let isSelected = newCredentialProvider == provider
    let tint = providerTint(provider)
    return Button {
      newCredentialProvider = provider
    } label: {
      VStack(spacing: 8) {
        providerLogo(provider, size: 23)
          .frame(width: 42, height: 42)
          .background(tint.opacity(0.14), in: RoundedRectangle(cornerRadius: 12, style: .continuous))
        Text(providerTitle(provider))
          .font(SerenityType.bodyMedium.weight(.semibold))
          .foregroundStyle(SerenityPalette.textPrimary)
      }
      .padding(.vertical, 14)
      .padding(.horizontal, 12)
      .frame(maxWidth: .infinity)
      .contentShape(RoundedRectangle(cornerRadius: 14, style: .continuous))
      .background(
        isSelected ? tint.opacity(0.10) : SerenityPalette.panelBackground,
        in: RoundedRectangle(cornerRadius: 14, style: .continuous)
      )
      .overlay(
        RoundedRectangle(cornerRadius: 14, style: .continuous)
          .stroke(isSelected ? tint : SerenityPalette.thinBorder, lineWidth: isSelected ? 2 : 1)
      )
    }
    .buttonStyle(.plain)
    .hoverCursor(.pointingHand)
  }

  private func credentialRow(_ credential: AICredentialEntity) -> some View {
    // One line where it fits; on a phone the model picker drops to a second line.
    ViewThatFits(in: .horizontal) {
      HStack(alignment: .center, spacing: 14) {
        credentialIdentity(credential)
        Spacer(minLength: 12)
        credentialModelPicker(credential)
          .frame(width: 220)
        modelRefreshButton(credential)
        credentialControls(credential)
      }
      VStack(alignment: .leading, spacing: 12) {
        HStack(alignment: .center, spacing: 12) {
          credentialIdentity(credential)
          Spacer(minLength: 8)
          credentialControls(credential)
        }
        HStack(spacing: 8) {
          credentialModelPicker(credential)
            .frame(maxWidth: .infinity)
          modelRefreshButton(credential)
        }
      }
    }
    .padding(14)
    .background(SerenityPalette.innerCardBackground, in: RoundedRectangle(cornerRadius: 12, style: .continuous))
    .overlay(
      RoundedRectangle(cornerRadius: 12, style: .continuous)
        .stroke(SerenityPalette.thinBorder, lineWidth: 1)
    )
  }

  private func credentialIdentity(_ credential: AICredentialEntity) -> some View {
    HStack(alignment: .center, spacing: 14) {
      providerLogo(credential.provider, size: 20)
        .frame(width: 38, height: 38)
        .background(providerTint(credential.provider).opacity(0.14), in: RoundedRectangle(cornerRadius: 10, style: .continuous))

      VStack(alignment: .leading, spacing: 3) {
        HStack(spacing: 8) {
          Text(credential.name)
            .font(SerenityType.bodyMedium.weight(.semibold))
            .foregroundStyle(SerenityPalette.textPrimary)
            .lineLimit(1)
          statusDot(isActive: credential.enabled)
        }
        Text("\(credentialProviderCaption(credential)) · \(credential.totalRequests) requests · \(credential.totalTokens) tokens")
          .font(SerenityType.caption)
          .foregroundStyle(SerenityPalette.textSecondary)
          .lineLimit(1)
      }
    }
  }

  private func credentialModelPicker(_ credential: AICredentialEntity) -> some View {
    SerenityDropdownField(
      placeholder: "Default",
      selection: Binding(
        get: { credential.modelPreference ?? "" },
        set: { model in
          Task {
            await appState.updateAICredentialModel(id: credential.id, modelPreference: model.isEmpty ? nil : model)
          }
        }
      ),
      options: credentialModelOptions(for: credential),
      searchable: true
    )
  }

  private func credentialControls(_ credential: AICredentialEntity) -> some View {
    HStack(spacing: 14) {
      Toggle("Enabled", isOn: Binding(
        get: { credential.enabled },
        set: { enabled in
          Task { await appState.updateAICredentialEnabled(id: credential.id, enabled: enabled) }
        }
      ))
      .serenitySwitch()
      .labelsHidden()

      Button {
        Task { await appState.deleteAICredential(id: credential.id) }
      } label: {
        Image(systemName: "trash")
          .font(SerenityType.scaledSystem(size: 14, weight: .semibold))
          .foregroundStyle(.red.opacity(0.85))
          .frame(width: 30, height: 30)
      }
      .buttonStyle(.plain)
      .hoverCursor(.pointingHand)
      .help("Delete credential")
    }
  }

  private func modelRefreshButton(_ credential: AICredentialEntity) -> some View {
    let refreshing = appState.aiModelRefreshesInFlight.contains(credential.id)
    let fetchedAt = AICredentialModelList(metadataJSON: credential.metadataJSON).fetchedAt
    let checked = fetchedAt.map { "last checked \($0.formatted(.relative(presentation: .named)))" } ?? "never checked"
    return Button {
      Task { await appState.refreshAICredentialModels(id: credential.id) }
    } label: {
      ZStack {
        if refreshing {
          ProgressView().controlSize(.small)
        } else {
          Image(systemName: "arrow.clockwise")
            .font(SerenityType.scaledSystem(size: 14, weight: .semibold))
            .foregroundStyle(SerenityPalette.textSecondary)
        }
      }
      .frame(width: 30, height: 30)
    }
    .buttonStyle(.plain)
    .hoverCursor(.pointingHand)
    .disabled(refreshing)
    .help("Check \(providerTitle(credential.provider)) for new models · \(checked)")
    .accessibilityLabel("Refresh models for \(credential.name)")
  }

  private func credentialProviderCaption(_ credential: AICredentialEntity) -> String {
    guard credential.provider == .custom,
          let domain = AIWorkflowService.decodeCredentialBaseURL(from: credential.metadataJSON),
          let host = URL(string: AIProviderEndpoint.normalizedCustomBase(domain) ?? "")?.host
    else {
      return providerTitle(credential.provider)
    }
    return host
  }

  private var credentialStatusText: String {
    if appState.aiCredentials.isEmpty {
      return "No keys"
    }
    let enabledCount = appState.aiCredentials.filter(\.enabled).count
    return "\(enabledCount) enabled of \(appState.aiCredentials.count)"
  }

  private var hasEnabledCredential: Bool {
    appState.aiCredentials.contains { $0.enabled }
  }

  private var providerDropdownOptions: [SerenityDropdownOption<AICredentialProvider>] {
    providerOptions.map { provider in
      SerenityDropdownOption(
        value: provider,
        title: providerTitle(provider),
        systemImage: providerIcon(provider),
        tint: providerTint(provider)
      )
    }
  }

  private func modelDropdownOptions(for provider: AICredentialProvider) -> [SerenityDropdownOption<String>] {
    let resolvedDefault = AIProviderModelCatalog.defaultModel(for: provider, verifiedModels: [])
    let subtitle = resolvedDefault.isEmpty ? "Use Serenity's recommended model" : "Uses \(resolvedDefault)"
    return [SerenityDropdownOption(value: "", title: "Default", subtitle: subtitle, systemImage: "sparkles", tint: SerenityPalette.accent)]
      + (appState.aiModelCatalog[provider] ?? []).map { model in
        SerenityDropdownOption(value: model, title: model, systemImage: "cpu", tint: providerTint(provider))
      }
  }

  private func credentialModelOptions(for credential: AICredentialEntity) -> [SerenityDropdownOption<String>] {
    let list = AICredentialModelList(metadataJSON: credential.metadataJSON)
    guard !list.models.isEmpty else {
      return modelDropdownOptions(for: credential.provider)
    }
    let resolvedDefault = AIProviderModelCatalog.defaultModel(for: credential.provider, verifiedModels: list.models)
    let fresh = list.models.filter { list.isNew($0) }
    var options = [
      SerenityDropdownOption(
        value: "",
        title: "Default",
        subtitle: resolvedDefault.isEmpty ? "Use Serenity's recommended model" : "Uses \(resolvedDefault)",
        systemImage: "sparkles",
        tint: SerenityPalette.accent
      )
    ]
    if let pref = credential.modelPreference, !pref.isEmpty, !list.offers(pref) {
      options.append(SerenityDropdownOption(
        value: pref,
        title: pref,
        subtitle: "No longer offered by \(providerTitle(credential.provider))",
        systemImage: "exclamationmark.triangle.fill",
        tint: .orange
      ))
    }
    options += fresh.map { model in
      SerenityDropdownOption(value: model, title: model, subtitle: "New", systemImage: "sparkle", tint: SerenityPalette.accent)
    }
    options += list.models.filter { !fresh.contains($0) }.map { model in
      SerenityDropdownOption(value: model, title: model, systemImage: "cpu", tint: providerTint(credential.provider))
    }
    return options
  }

  private var providerOptions: [AICredentialProvider] {
    [.openai, .gemini, .anthropic, .nvidia, .custom]
  }

  private func providerTitle(_ provider: AICredentialProvider) -> String {
    switch provider {
    case .openai:
      return "OpenAI"
    case .gemini:
      return "Gemini"
    case .anthropic:
      return "Anthropic"
    case .nvidia:
      return "NVIDIA NIM"
    case .custom:
      return "Custom"
    }
  }

  @ViewBuilder
  private func providerLogo(_ provider: AICredentialProvider, size: CGFloat) -> some View {
    if let asset = providerLogoAsset(provider) {
      Image(asset)
        .renderingMode(.template)
        .resizable()
        .scaledToFit()
        .foregroundStyle(providerTint(provider))
        .frame(width: size, height: size)
        .accessibilityHidden(true)
    } else {
      Image(systemName: providerIcon(provider))
        .font(SerenityType.scaledSystem(size: size, weight: .semibold))
        .foregroundStyle(providerTint(provider))
        .frame(width: size, height: size)
        .accessibilityHidden(true)
    }
  }

  private func providerLogoAsset(_ provider: AICredentialProvider) -> String? {
    switch provider {
    case .openai:
      return "ProviderOpenAI"
    case .gemini:
      return "ProviderGemini"
    case .anthropic:
      return "ProviderAnthropic"
    case .nvidia:
      return "ProviderNvidia"
    case .custom:
      return nil
    }
  }

  private func providerIcon(_ provider: AICredentialProvider) -> String {
    switch provider {
    case .openai:
      return "sparkles"
    case .gemini:
      return "diamond.fill"
    case .anthropic:
      return "brain.head.profile"
    case .nvidia:
      return "cpu.fill"
    case .custom:
      return "globe"
    }
  }

  private func providerTint(_ provider: AICredentialProvider) -> Color {
    switch provider {
    case .openai:
      return SerenityPalette.accent
    case .gemini:
      return .purple
    case .anthropic:
      return .orange
    case .nvidia:
      return .green
    case .custom:
      return .teal
    }
  }

  private func statusDot(isActive: Bool) -> some View {
    Circle()
      .fill(isActive ? Color.green : Color.orange)
      .frame(width: 8, height: 8)
  }

  private var backendPanel: some View {
    settingsPanel(
      title: "Backend Configuration",
      subtitle: "Data residency and connectivity",
      systemImage: "server.rack",
      tint: backendValidation.isAvailable ? .green : .orange
    ) {
      VStack(alignment: .leading, spacing: 14) {
        settingsField("Primary backend", help: "Controls the active storage adapter used by the app.") {
          SerenityDropdownField(
            placeholder: "Primary backend",
            selection: $appState.settings.backendProfile,
            options: backendProfileDropdownOptions
          )
          .frame(maxWidth: compactLayout ? .infinity : 300, alignment: .leading)
        }

        statusBanner(
          backendValidation.message,
          systemImage: backendValidation.isAvailable ? "checkmark.circle.fill" : "exclamationmark.triangle.fill",
          tint: backendValidation.isAvailable ? .green : .orange
        )

        Divider()
          .overlay(SerenityPalette.thinBorder)

        settingsField("Edit configuration", help: "Select a backend profile, then update its connection details.") {
          SerenityDropdownField(
            placeholder: "Edit configuration",
            selection: $backendConfigProfile,
            options: backendProfileDropdownOptions
          )
          .frame(maxWidth: compactLayout ? .infinity : 300, alignment: .leading)
        }

        backendConfigurationEditor

        HStack(spacing: 10) {
          Button {
            Task {
              await appState.refreshActiveBackendValidation()
            }
          } label: {
            Label("Validate active backend", systemImage: "checkmark.seal")
          }
          .buttonStyle(SerenitySecondaryButtonStyle())
          .hoverCursor(.pointingHand)

          backendSwitchStatus
        }
      }
    }
  }

  private var authPanel: some View {
    settingsPanel(
      title: "Auth Session",
      subtitle: "Sign-in and OAuth setup",
      systemImage: "person.badge.key",
      tint: authOverviewTint
    ) {
      VStack(alignment: .leading, spacing: 14) {
        authSessionStatus

        Divider()
          .overlay(SerenityPalette.thinBorder)

        VStack(alignment: .leading, spacing: 10) {
          Text("OAuth Configuration")
            .font(SerenityType.bodyMedium)
            .foregroundStyle(SerenityPalette.textPrimary)

          settingsField("Base URL") {
            TextField("https://...", text: $oauthBaseURL)
              .textFieldStyle(.plain)
              .serenityInputField()
          }

          settingsField("Client ID") {
            TextField("Client ID", text: $oauthClientID)
              .textFieldStyle(.plain)
              .serenityInputField()
          }

          settingsField("Redirect URI") {
            TextField("Redirect URI", text: $oauthRedirectURI)
              .textFieldStyle(.plain)
              .serenityInputField()
          }

          if let oauthConfigurationError {
            statusBanner(oauthConfigurationError, systemImage: "xmark.octagon.fill", tint: .red)
          }

          if !isOAuthConfigured {
            statusBanner(
              "Save OAuth configuration to enable sign in on this Mac.",
              systemImage: "exclamationmark.triangle.fill",
              tint: .orange
            )
          }

          HStack(spacing: 10) {
            Button {
              let submittedBaseURL = oauthBaseURL
              let submittedClientID = oauthClientID
              let submittedRedirectURI = oauthRedirectURI
              Task {
                do {
                  try await appState.saveOAuthConfiguration(
                    baseURL: submittedBaseURL,
                    clientID: submittedClientID,
                    redirectURI: submittedRedirectURI
                  )
                  oauthConfigurationError = nil
                  syncOAuthConfigurationFields()
                } catch {
                  oauthConfigurationError = error.localizedDescription
                }
              }
            } label: {
              Label("Save OAuth config", systemImage: "square.and.arrow.down")
            }
            .buttonStyle(SerenityPrimaryButtonStyle())
            .hoverCursor(.pointingHand)

            Button {
              Task {
                await appState.clearOAuthConfiguration()
                oauthConfigurationError = nil
                syncOAuthConfigurationFields()
              }
            } label: {
              Label("Clear", systemImage: "xmark")
            }
            .buttonStyle(SerenitySecondaryButtonStyle())
            .hoverCursor(.pointingHand)
          }
        }

        Divider()
          .overlay(SerenityPalette.thinBorder)

        VStack(alignment: .leading, spacing: 10) {
          Text("Authorization")
            .font(SerenityType.bodyMedium)
            .foregroundStyle(SerenityPalette.textPrimary)

          settingsField("Authorization code") {
            TextField("Paste OAuth authorization code", text: $authorizationCode)
              .textFieldStyle(.plain)
              .serenityInputField()
          }

          HStack(spacing: 10) {
            Button {
              let submittedCode = authorizationCode
              Task {
                await appState.loginWithAuthorizationCode(submittedCode)
                if case .authenticated = appState.authSessionState {
                  authorizationCode = ""
                }
              }
            } label: {
              Label("Sign in", systemImage: "arrow.right.circle")
            }
            .buttonStyle(SerenityPrimaryButtonStyle())
            .disabled(authorizationCode.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty || !isOAuthConfigured)
            .hoverCursor(.pointingHand)

            Button {
              Task {
                await appState.logout()
              }
            } label: {
              Label("Sign out", systemImage: "rectangle.portrait.and.arrow.right")
            }
            .buttonStyle(SerenitySecondaryButtonStyle())
            .hoverCursor(.pointingHand)
          }
        }
      }
    }
  }

  private var appLockPanel: some View {
    settingsPanel(
      title: "App Lock",
      subtitle: "Local device protection",
      systemImage: "lock.shield",
      tint: appState.settings.localLockEnabled ? .green : SerenityPalette.textSecondary
    ) {
      VStack(alignment: .leading, spacing: 14) {
        Toggle(
          "Enable local app lock",
          isOn: Binding(
            get: { appState.settings.localLockEnabled },
            set: { newValue in
              if newValue {
                appState.settings.localLockEnabled = true
              } else {
                Task {
                  await appState.handleLocalLockToggle(false)
                  localLockPassword = ""
                  localLockConfirmPassword = ""
                  unlockPassword = ""
                  localLockFormError = nil
                }
              }
            }
          )
        )
        .serenitySwitch()

        statusBanner(
          appState.statusMessage(for: appState.localLockStatus),
          systemImage: appState.settings.localLockEnabled ? "checkmark.shield.fill" : "shield",
          tint: appState.settings.localLockEnabled ? .green : SerenityPalette.textSecondary
        )

        if appState.settings.localLockEnabled, case .disabled = appState.localLockStatus {
          Divider()
            .overlay(SerenityPalette.thinBorder)

          VStack(alignment: .leading, spacing: 10) {
            Text("Set Local Lock Password")
              .font(SerenityType.bodyMedium)
              .foregroundStyle(SerenityPalette.textPrimary)

            SecureField("New password", text: $localLockPassword)
              .textFieldStyle(.plain)
              .serenityInputField()

            SecureField("Confirm password", text: $localLockConfirmPassword)
              .textFieldStyle(.plain)
              .serenityInputField()

            if let localLockFormError {
              statusBanner(localLockFormError, systemImage: "xmark.octagon.fill", tint: .red)
            }

            Button {
              let password = localLockPassword.trimmingCharacters(in: .whitespacesAndNewlines)
              let confirmation = localLockConfirmPassword.trimmingCharacters(in: .whitespacesAndNewlines)
              guard !password.isEmpty else {
                localLockFormError = "Password cannot be empty."
                return
              }
              guard password == confirmation else {
                localLockFormError = "Passwords do not match."
                return
              }

              localLockFormError = nil
              Task {
                await appState.handleLocalLockToggle(true, password: password)
                if case .unlocked = appState.localLockStatus {
                  localLockPassword = ""
                  localLockConfirmPassword = ""
                }
              }
            } label: {
              Label("Set password and enable lock", systemImage: "key.fill")
            }
            .buttonStyle(SerenityPrimaryButtonStyle())
            .hoverCursor(.pointingHand)
          }
        }

        if appState.settings.localLockEnabled {
          Divider()
            .overlay(SerenityPalette.thinBorder)

          VStack(alignment: .leading, spacing: 10) {
            Text("Unlock Controls")
              .font(SerenityType.bodyMedium)
              .foregroundStyle(SerenityPalette.textPrimary)

            SecureField("Enter local lock password", text: $unlockPassword)
              .textFieldStyle(.plain)
              .serenityInputField()

            HStack(spacing: 10) {
              Button {
                let submittedPassword = unlockPassword
                Task {
                  await appState.unlockAppWithPassword(submittedPassword)
                  if case .unlocked = appState.localLockStatus {
                    unlockPassword = ""
                  }
                }
              } label: {
                Label("Unlock", systemImage: "lock.open")
              }
              .buttonStyle(SerenitySecondaryButtonStyle())
              .hoverCursor(.pointingHand)

              Button {
                Task {
                  await appState.lockAppNow()
                }
              } label: {
                Label("Lock now", systemImage: "lock")
              }
              .buttonStyle(SerenitySecondaryButtonStyle())
              .hoverCursor(.pointingHand)
            }
          }
        }

        biometricStatus
      }
    }
  }

  private var diagnosticsPanel: some View {
    settingsPanel(
      title: "Backend Diagnostics",
      subtitle: "\(appState.backendDiagnosticsLines.count) lines",
      systemImage: "waveform.path.ecg.rectangle",
      tint: SerenityPalette.accent
    ) {
      VStack(alignment: .leading, spacing: 12) {
        if appState.backendDiagnosticsLines.isEmpty {
          statusBanner(
            "No diagnostics available yet.",
            systemImage: "info.circle",
            tint: SerenityPalette.textSecondary
          )
        } else {
          VStack(alignment: .leading, spacing: 6) {
            ForEach(appState.backendDiagnosticsLines, id: \.self) { line in
              Text(line)
                .font(SerenityType.caption)
                .foregroundStyle(SerenityPalette.textSecondary)
                .textSelection(.enabled)
                .fixedSize(horizontal: false, vertical: true)
            }
          }
        }

        Button {
          Task {
            await appState.refreshActiveBackendValidation()
            await appState.refreshBackendDiagnostics()
          }
        } label: {
          Label("Refresh diagnostics", systemImage: "arrow.clockwise")
        }
        .buttonStyle(SerenitySecondaryButtonStyle())
        .hoverCursor(.pointingHand)
      }
    }
  }

  private func settingsPanel<Content: View>(
    title: String,
    subtitle: String,
    systemImage: String,
    tint: Color,
    @ViewBuilder content: () -> Content
  ) -> some View {
    VStack(alignment: .leading, spacing: 16) {
      HStack(alignment: .center, spacing: 12) {
        Image(systemName: systemImage)
          .font(SerenityType.scaledSystem(size: 15, weight: .semibold))
          .foregroundStyle(tint)
          .frame(width: 34, height: 34)
          .background(tint.opacity(0.12), in: RoundedRectangle(cornerRadius: 10, style: .continuous))
          .overlay(
            RoundedRectangle(cornerRadius: 10, style: .continuous)
              .stroke(tint.opacity(0.16), lineWidth: 1)
          )

        VStack(alignment: .leading, spacing: 2) {
          Text(title)
            .font(SerenityType.sectionTitle)
            .foregroundStyle(SerenityPalette.textPrimary)
          Text(subtitle)
            .font(SerenityType.caption)
            .foregroundStyle(SerenityPalette.textSecondary)
        }

        Spacer(minLength: 0)
      }

      content()
    }
    .padding(16)
    .frame(maxWidth: .infinity, alignment: .topLeading)
    .background(SerenityPalette.panelBackground, in: RoundedRectangle(cornerRadius: 14, style: .continuous))
    .overlay(
      RoundedRectangle(cornerRadius: 14, style: .continuous)
        .stroke(SerenityPalette.border, lineWidth: 1)
    )
  }

  private func settingsField<Content: View>(
    _ label: String,
    help: String? = nil,
    @ViewBuilder content: () -> Content
  ) -> some View {
    VStack(alignment: .leading, spacing: 7) {
      Text(label)
        .font(SerenityType.caption)
        .foregroundStyle(SerenityPalette.textSecondary)

      content()

      if let help {
        Text(help)
          .font(SerenityType.caption)
          .foregroundStyle(SerenityPalette.textSecondary)
          .fixedSize(horizontal: false, vertical: true)
      }
    }
  }

  private func statusBanner(_ message: String, systemImage: String, tint: Color) -> some View {
    HStack(alignment: .top, spacing: 9) {
      Image(systemName: systemImage)
        .font(SerenityType.scaledSystem(size: 12, weight: .semibold))
        .foregroundStyle(tint)
        .frame(width: 16)

      Text(message)
        .font(SerenityType.caption)
        .foregroundStyle(SerenityPalette.textSecondary)
        .fixedSize(horizontal: false, vertical: true)

      Spacer(minLength: 0)
    }
    .padding(.horizontal, 12)
    .padding(.vertical, 10)
    .background(tint.opacity(0.10), in: RoundedRectangle(cornerRadius: 10, style: .continuous))
    .overlay(
      RoundedRectangle(cornerRadius: 10, style: .continuous)
        .stroke(tint.opacity(0.24), lineWidth: 1)
    )
  }

  private var backendValidation: BackendProfileValidationState {
    appState.validationState(for: appState.settings.backendProfile)
  }

  private func backendProfileSubtitle(_ profile: BackendProfile) -> String {
    switch profile {
    case .sqliteLocal:
      return "Private storage on this Mac"
    case .serenityCloud:
      return "Sync through Serenity Cloud"
    case .externalPostgres:
      return "Use a custom PostgreSQL database"
    }
  }

  private func backendProfileIcon(_ profile: BackendProfile) -> String {
    switch profile {
    case .sqliteLocal:
      return "internaldrive"
    case .serenityCloud:
      return "cloud.fill"
    case .externalPostgres:
      return "server.rack"
    }
  }

  private func backendProfileTint(_ profile: BackendProfile) -> Color {
    switch profile {
    case .sqliteLocal:
      return SerenityPalette.accent
    case .serenityCloud:
      return .purple
    case .externalPostgres:
      return .orange
    }
  }

  private func sslModeSubtitle(_ mode: String) -> String {
    switch mode {
    case "disable":
      return "No encrypted transport"
    case "prefer":
      return "Use TLS when available"
    case "require":
      return "Require encrypted transport"
    case "verify-ca":
      return "Validate the certificate authority"
    case "verify-full":
      return "Validate CA and hostname"
    default:
      return "PostgreSQL SSL setting"
    }
  }

  private var authOverviewTint: Color {
    switch appState.authSessionState {
    case .authenticated:
      return .green
    case .failed:
      return .red
    case .authenticating, .refreshing:
      return SerenityPalette.accent
    case .unauthenticated:
      return isOAuthConfigured ? SerenityPalette.textSecondary : .orange
    }
  }

  @ViewBuilder
  private var backendConfigurationEditor: some View {
    switch backendConfigProfile {
    case .sqliteLocal:
      statusBanner(
        "SQLite local backend is ready with no additional setup.",
        systemImage: "checkmark.circle.fill",
        tint: .green
      )

    case .serenityCloud:
      VStack(alignment: .leading, spacing: 12) {
        Text("Serenity Cloud")
          .font(SerenityType.bodyMedium)
          .foregroundStyle(SerenityPalette.textPrimary)

        Text("Sign in under Auth Session, then use your signed-in session to configure cloud access automatically.")
          .font(SerenityType.caption)
          .foregroundStyle(SerenityPalette.textSecondary)
          .fixedSize(horizontal: false, vertical: true)

        settingsField("Base URL") {
          TextField("https://...", text: $cloudBaseURL)
            .textFieldStyle(.plain)
            .serenityInputField()
        }

        if hasAuthenticatedSession {
          statusBanner(
            "Signed-in session available for one-click cloud setup.",
            systemImage: "checkmark.circle.fill",
            tint: .green
          )
        } else {
          statusBanner(
            "Not signed in yet. Use Auth Session below, or provide an access token manually.",
            systemImage: "exclamationmark.triangle.fill",
            tint: .orange
          )
        }

        settingsField("Access token") {
          SecureField("Access token", text: $cloudAccessToken)
            .textFieldStyle(.plain)
            .serenityInputField()
        }

        ViewThatFits(in: .horizontal) {
          HStack(spacing: 10) {
            serenityCloudActions
          }

          VStack(alignment: .leading, spacing: 10) {
            serenityCloudActions
          }
        }
      }

    case .externalPostgres:
      VStack(alignment: .leading, spacing: 12) {
        Text("External PostgreSQL")
          .font(SerenityType.bodyMedium)
          .foregroundStyle(SerenityPalette.textPrimary)

        settingsField("Host") {
          TextField("Host", text: $postgresHost)
            .textFieldStyle(.plain)
            .serenityInputField()
        }

        HStack(alignment: .top, spacing: 10) {
          settingsField("Port") {
            TextField("Port", text: $postgresPort)
              .textFieldStyle(.plain)
              .serenityInputField()
          }
          .frame(maxWidth: 140)

          settingsField("SSL mode") {
            SerenityDropdownField(
              placeholder: "SSL mode",
              selection: $postgresSSLMode,
              options: postgresSSLModeDropdownOptions
            )
            .frame(maxWidth: .infinity, alignment: .leading)
          }
        }

        settingsField("Database") {
          TextField("Database", text: $postgresDatabase)
            .textFieldStyle(.plain)
            .serenityInputField()
        }

        settingsField("Username") {
          TextField("Username", text: $postgresUsername)
            .textFieldStyle(.plain)
            .serenityInputField()
        }

        settingsField("Password") {
          SecureField("Password", text: $postgresPassword)
            .textFieldStyle(.plain)
            .serenityInputField()
        }

        ViewThatFits(in: .horizontal) {
          HStack(spacing: 10) {
            postgresConfigurationActions
          }

          VStack(alignment: .leading, spacing: 10) {
            postgresConfigurationActions
          }
        }
      }
    }
  }

  @ViewBuilder
  private var postgresConfigurationActions: some View {
    Button {
      Task {
        await appState.configureExternalPostgres(
          host: postgresHost,
          port: postgresPort,
          database: postgresDatabase,
          username: postgresUsername,
          password: postgresPassword,
          sslMode: postgresSSLMode
        )
      }
    } label: {
      Label("Save PostgreSQL config", systemImage: "square.and.arrow.down")
    }
    .buttonStyle(SerenityPrimaryButtonStyle())
    .hoverCursor(.pointingHand)

    Button {
      Task {
        await appState.clearExternalPostgresConfiguration()
        postgresPassword = ""
      }
    } label: {
      Label("Clear", systemImage: "xmark")
    }
    .buttonStyle(SerenitySecondaryButtonStyle())
    .hoverCursor(.pointingHand)
  }

  @ViewBuilder
  private var serenityCloudActions: some View {
    Button {
      Task {
        await appState.configureSerenityCloudFromSignedInSession(baseURLOverride: cloudBaseURL)
        cloudAccessToken = ""
      }
    } label: {
      Label("Use signed-in session", systemImage: "person.crop.circle.badge.checkmark")
    }
    .buttonStyle(SerenityPrimaryButtonStyle())
    .disabled(!hasAuthenticatedSession)
    .hoverCursor(.pointingHand)

    Button {
      Task {
        await appState.configureSerenityCloud(baseURL: cloudBaseURL, accessToken: cloudAccessToken)
      }
    } label: {
      Label("Save cloud config", systemImage: "square.and.arrow.down")
    }
    .buttonStyle(SerenitySecondaryButtonStyle())
    .hoverCursor(.pointingHand)

    Button {
      Task {
        await appState.clearSerenityCloudConfiguration()
        cloudAccessToken = ""
      }
    } label: {
      Label("Clear", systemImage: "xmark")
    }
    .buttonStyle(SerenitySecondaryButtonStyle())
    .hoverCursor(.pointingHand)
  }

  @ViewBuilder
  private var backendSwitchStatus: some View {
    switch appState.backendSwitchState {
    case .idle:
      EmptyView()
    case .switching(let target):
      Label("Switching to \(target.title)...", systemImage: "arrow.triangle.2.circlepath")
        .font(SerenityType.caption)
    case .succeeded(let message):
      Text(message)
        .font(SerenityType.caption)
        .foregroundStyle(SerenityPalette.routineAccent)
    case .failed(let message):
      Text(message)
        .font(SerenityType.caption)
        .foregroundStyle(.red)
    }
  }

  @ViewBuilder
  private var authSessionStatus: some View {
    switch appState.authSessionState {
    case .unauthenticated:
      Text("Not signed in")
        .foregroundStyle(SerenityPalette.textSecondary)
    case .authenticating:
      Text("Authenticating...")
        .foregroundStyle(SerenityPalette.textSecondary)
    case .authenticated(let session):
      Text("Signed in as \(session.userEmail)")
      Text("User ID: \(session.userID)")
        .font(SerenityType.caption)
        .foregroundStyle(SerenityPalette.textSecondary)
    case .refreshing:
      Text("Refreshing session...")
        .foregroundStyle(SerenityPalette.textSecondary)
    case .failed(let message):
      Text("Auth error: \(message)")
        .foregroundStyle(.red)
    }
  }

  @ViewBuilder
  private var biometricStatus: some View {
    switch appState.biometricAvailability {
    case .available:
      Button("Unlock with biometrics or passcode") {
        Task {
          await appState.unlockAppWithBiometrics()
        }
      }
      .buttonStyle(SerenitySecondaryButtonStyle())
      .hoverCursor(.pointingHand)
    case .unavailable(let reason):
      Text("Biometric authentication unavailable: \(reason)")
        .font(SerenityType.caption)
        .foregroundStyle(SerenityPalette.textSecondary)
    }
  }

  private var isOAuthConfigured: Bool {
    appState.oauthConfigurationForSettings() != nil
  }

  private var hasAuthenticatedSession: Bool {
    if case .authenticated = appState.authSessionState {
      return true
    }

    return false
  }

  private func loadStoredSettingsValuesIfNeeded() {
    guard !loadedStoredSettingsValues else { return }
    loadedStoredSettingsValues = true

    syncOAuthConfigurationFields()

    let existingCloudBaseURL = appState.cloudBaseURLForSettings()
    if !existingCloudBaseURL.isEmpty {
      cloudBaseURL = existingCloudBaseURL
    } else if let oauthConfiguration = appState.oauthConfigurationForSettings() {
      cloudBaseURL = oauthConfiguration.baseURL.absoluteString
    }

    backendConfigProfile = appState.settings.backendProfile

    if let diagnostics = appState.externalPostgresDiagnosticsForSettings() {
      postgresHost = diagnostics.host
      postgresPort = String(diagnostics.port)
      postgresDatabase = diagnostics.database
      postgresUsername = diagnostics.username
      postgresSSLMode = diagnostics.sslMode
    }
  }

  private func syncOAuthConfigurationFields() {
    guard let configuration = appState.oauthConfigurationForSettings() else {
      oauthBaseURL = ""
      oauthClientID = ""
      oauthRedirectURI = ""
      return
    }

    oauthBaseURL = configuration.baseURL.absoluteString
    oauthClientID = configuration.clientID
    oauthRedirectURI = configuration.redirectURI
  }
}

/// Today's header over an empty page, with a fingerprint or face in a ring where the day will be.
private struct LocalLockOverlayView: View {
  @EnvironmentObject private var appState: AppState
  @Environment(\.serenityCompactLayout) private var compactLayout
  @Environment(\.accessibilityReduceMotion) private var reduceMotion
#if os(macOS)
  @Environment(\.controlActiveState) private var controlActiveState
#else
  @Environment(\.scenePhase) private var scenePhase
#endif
  @State private var password = ""
  @State private var revealPassword = false
  @State private var isUnlockingWithPassword = false
  @State private var isUnlockingWithBiometrics = false
  @State private var biometry = LABiometryType.none
  @State private var checkedBiometry = false
  @State private var autoPrompt = LockAutoPrompt()
  @State private var prefersPassword = false
  @State private var misses = 0
  @State private var lastTryMissed = false
  @State private var shakes: CGFloat = 0
  @State private var ringHovered = false
  @FocusState private var passwordFieldFocused: Bool

  private static let missesBeforePassword = 3
  /// How far down the space under the greeting the ring and the password field are centred. High
  /// enough on touch screens to clear the keyboard, so the field need not move for it.
#if os(macOS)
  private static let entryPosition: CGFloat = 0.5
#else
  private static let entryPosition: CGFloat = 0.3
#endif

  var body: some View {
    GeometryReader { proxy in
      VStack(alignment: .leading, spacing: 0) {
        TimelineView(.everyMinute) { context in
          GreetingBlock(
            now: context.date,
            sentence: "Your day is locked.",
            titleFont: compactLayout ? .system(size: 34, weight: .bold) : SerenityType.pageTitle
          )
        }
        .padding(.leading, greetingInset(in: proxy).width)
        .padding(.top, greetingInset(in: proxy).height)

        ZStack(alignment: Alignment(horizontal: .center, vertical: .lockEntry)) {
          Color.clear
            .alignmentGuide(.lockEntry) { $0.height * Self.entryPosition }
          VStack(spacing: 14) {
            if showsPassword {
              passwordEntry
            } else if checkedBiometry {
              ringEntry
            }
            if let warning = lockoutMessage ?? attemptsWarning {
              Label(warning, systemImage: "exclamationmark.triangle")
                .font(.system(size: 13))
                .foregroundStyle(SerenityPalette.attention)
                .multilineTextAlignment(.center)
            }
          }
        }
        .padding(.horizontal, SerenityContentDensity.from(width: proxy.size.width).contentPadding)
      }
      .padding(.bottom, 16)
    }
    .ignoresSafeArea(.keyboard)
    .background { SerenityPalette.windowBackground.ignoresSafeArea() }
    .onChange(of: isInFront, initial: true) { promptOnce() }
    .onChange(of: isUnlocked) { _, unlocked in
      // Locked again while the last unlock was still fading out.
      guard !unlocked else { return }
      autoPrompt.reset()
      misses = 0
      lastTryMissed = false
      prefersPassword = false
      promptOnce()
    }
  }

  /// On a wide screen, exactly where Today's header is, so nothing moves when the day fades in.
  private func greetingInset(in proxy: GeometryProxy) -> CGSize {
    guard !compactLayout else {
      return CGSize(width: SerenityContentDensity.from(width: proxy.size.width).contentPadding, height: 16)
    }
    let frame = proxy.frame(in: .global)
    if let origin = appState.todayHeaderOrigin {
      return CGSize(width: origin.x - frame.minX, height: origin.y - frame.minY)
    }
    // Today has not been drawn yet, such as a window first opened while locked.
    let sidebar = SerenityChromeMetrics.sidebarIdealWidth
    let padding = SerenityContentDensity.from(width: proxy.size.width - sidebar).contentPadding
#if os(macOS)
    return CGSize(width: sidebar + padding, height: 16 - frame.minY)
#else
    return CGSize(width: sidebar + padding, height: SerenityChromeMetrics.rowHeight + padding)
#endif
  }

  private var isInFront: Bool {
#if os(macOS)
    controlActiveState == .key
#else
    scenePhase == .active
#endif
  }

  private func promptOnce() {
    // Read here too, since a lid can open or a finger be enrolled while the app is behind.
    biometry = BiometricAuthService.readyBiometry()
    checkedBiometry = true
    if autoPrompt.shouldStart(inFront: isInFront, sensorReady: !showsPassword) {
      unlockWithBiometrics()
    }
  }

  // MARK: Ring

  private var ringEntry: some View {
    VStack(spacing: 14) {
      Button(action: unlockWithBiometrics) {
        ring
      }
      .buttonStyle(LockRingButtonStyle())
      .hoverCursor(.pointingHand)
      .disabled(isUnlockingWithBiometrics || isUnlocked)
      .accessibilityLabel(isUnlocked ? "Unlocked" : "\(biometryName) to open")
      .alignmentGuide(.lockEntry) { $0[VerticalAlignment.center] }
      .onHover { ringHovered = $0 }
      .onDisappear { ringHovered = false }

      VStack(spacing: 3) {
        Text(ringPrompt)
          .font(.system(size: compactLayout ? 15 : 17, weight: .medium))
          .contentTransition(.opacity)
          .animation(readingAnimation, value: isUnlockingWithBiometrics)
        Button {
          prefersPassword = true
        } label: {
#if os(macOS)
          Text("or press Return for your password")
#else
          Text("Use password")
            .frame(minHeight: SerenityTouchMetrics.minimumTarget)
            .contentShape(Rectangle())
#endif
        }
        .buttonStyle(.plain)
        .font(.system(size: compactLayout ? 15 : 12))
        .foregroundStyle(SerenityPalette.textSecondary)
        .keyboardShortcut(.defaultAction)
        .hoverCursor(.pointingHand)
      }
      .opacity(isUnlocked ? 0 : 1)
    }
  }

  /// Only the system prompt reads a finger or face; without one the ring is a button and says so.
  private var ringPrompt: String {
    if isUnlockingWithBiometrics { return "\(biometryName) to open" }
#if os(macOS)
    return "Click to use \(biometryName)"
#else
    return "Tap to use \(biometryName)"
#endif
  }

  private var readingAnimation: Animation? {
    reduceMotion ? nil : .easeOut(duration: 0.2)
  }

  private var ringTint: Color {
    if isUnlocked { return SerenityPalette.routineAccent }
    if lastTryMissed { return SerenityPalette.attention }
    return ringHovered && !isUnlockingWithBiometrics ? SerenityPalette.textSecondary : SerenityPalette.border
  }

  private var ring: some View {
    let side: CGFloat = compactLayout ? 72 : 120
    return ZStack {
      Circle().strokeBorder(ringTint, lineWidth: 1.5)
      if isUnlockingWithBiometrics && !isUnlocked {
        TimelineView(.animation(minimumInterval: 1 / 30, paused: reduceMotion)) { context in
          Circle()
            .inset(by: 0.75)
            .trim(from: 0, to: 0.28)
            .stroke(SerenityPalette.accent, style: StrokeStyle(lineWidth: 1.5, lineCap: .round))
            .rotationEffect(.degrees(reduceMotion ? -90 : context.date.timeIntervalSinceReferenceDate.truncatingRemainder(dividingBy: 2.6) / 2.6 * 360))
        }
      }
      Image(systemName: isUnlocked ? "checkmark" : biometry == .faceID ? "faceid" : "touchid")
        .font(.system(size: side * (isUnlocked ? 0.36 : 0.46), weight: .light))
        .foregroundStyle(isUnlocked ? SerenityPalette.routineAccent : SerenityPalette.textPrimary)
    }
    .frame(width: side, height: side)
    .contentShape(Circle())
    // Inside the shake, which keeps its own timing.
    .animation(readingAnimation, value: isUnlockingWithBiometrics)
    .modifier(LockShake(animatableData: shakes))
    .animation(.easeOut(duration: 0.2), value: isUnlocked)
  }

  // MARK: Password

  private var passwordEntry: some View {
    VStack(spacing: 14) {
      HStack(spacing: 10) {
        Image(systemName: "key")
          .foregroundStyle(SerenityPalette.textSecondary)
          .accessibilityHidden(true)
        Group {
          if revealPassword {
            TextField("Password", text: $password)
          } else {
            SecureField("Password", text: $password)
          }
        }
        .textFieldStyle(.plain)
        .focused($passwordFieldFocused)
        .submitLabel(.go)
        .onSubmit(unlockWithPassword)

        iconButton(revealPassword ? "eye.slash" : "eye", label: revealPassword ? "Hide password" : "Show password") {
          revealPassword.toggle()
        }
        if isUnlockingWithPassword {
          ProgressView()
            .controlSize(.small)
            .frame(width: 22, height: 22)
        } else {
          iconButton("return", label: "Unlock", action: unlockWithPassword)
            .disabled(unlockDisabled)
            .opacity(unlockDisabled ? 0.45 : 1)
        }
      }
      .serenityInputField()
      .frame(maxWidth: 300)
      .disabled(isLockedOut || isUnlockingWithPassword || isUnlocked)
      .onAppear { passwordFieldFocused = true }
      .alignmentGuide(.lockEntry) { $0[VerticalAlignment.center] }

      HStack(spacing: 18) {
        if isBiometricAvailable {
          textButton(biometricButtonTitle) {
            prefersPassword = false
            misses = 0
            unlockWithBiometrics()
          }
          .disabled(isLockedOut || isUnlockingWithPassword || isUnlockingWithBiometrics)
        }
        textButton("Forgot your password?") {
          appState.setSection(.settings)
          appState.showToast("Open Settings to reset your local lock password.")
        }
      }
    }
  }

  private func iconButton(_ symbol: String, label: String, action: @escaping () -> Void) -> some View {
    Button(action: action) {
      Image(systemName: symbol)
        .font(.system(size: 13, weight: .medium))
        .foregroundStyle(SerenityPalette.textSecondary)
        .frame(width: 22, height: 22)
        .contentShape(Rectangle())
    }
    .buttonStyle(.plain)
    .hoverCursor(.pointingHand)
    .accessibilityLabel(label)
  }

  private func textButton(_ title: String, action: @escaping () -> Void) -> some View {
    Button(action: action) {
      Text(title)
        .font(.system(size: compactLayout ? 15 : 12))
        .foregroundStyle(SerenityPalette.textSecondary)
        .frame(minHeight: compactLayout ? SerenityTouchMetrics.minimumTarget : 0)
        .contentShape(Rectangle())
    }
    .buttonStyle(.plain)
    .hoverCursor(.pointingHand)
  }

  // MARK: State

  private var showsPassword: Bool {
    guard checkedBiometry, !isUnlocked else { return false }
    return prefersPassword || isLockedOut || !isBiometricAvailable || biometry == .none || misses >= Self.missesBeforePassword
  }

  private var biometryName: String {
    biometry == .faceID ? "Face ID" : "Touch ID"
  }

  /// With no sensor the same system prompt still takes the account password or passcode.
  private var biometricButtonTitle: String {
    if biometry != .none { return "Use \(biometryName)" }
#if os(macOS)
    return "Use Mac password"
#else
    return "Use device passcode"
#endif
  }

  private var isUnlocked: Bool {
    !appState.isLockOverlayVisible
  }

  private var unlockDisabled: Bool {
    password.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty || isLockedOut || isUnlockingWithPassword || isUnlockingWithBiometrics
  }

  private var isLockedOut: Bool {
    if case .lockedOut = appState.localLockStatus {
      return true
    }
    return false
  }

  private var isBiometricAvailable: Bool {
    if case .available = appState.biometricAvailability {
      return true
    }
    return false
  }

  private var attemptsWarning: String? {
    guard case .locked(let attemptsRemaining) = appState.localLockStatus else { return nil }
    guard attemptsRemaining < 5 else { return nil }
    if attemptsRemaining == 1 {
      return "Last attempt before temporary lockout"
    }
    return "\(attemptsRemaining) attempts remaining"
  }

  private var lockoutMessage: String? {
    guard case .lockedOut(let until) = appState.localLockStatus else { return nil }
    let remainingSeconds = max(0, Int(until.timeIntervalSinceNow.rounded(.up)))
    if remainingSeconds <= 0 {
      return "Too many failed attempts. Try again shortly."
    }
    return "Too many failed attempts. Try again in \(formattedDuration(seconds: remainingSeconds))."
  }

  private func formattedDuration(seconds: Int) -> String {
    let minutes = seconds / 60
    let remainder = seconds % 60
    if minutes > 0 {
      return "\(minutes)m \(remainder)s"
    }
    return "\(remainder)s"
  }

  private func unlockWithPassword() {
    guard !unlockDisabled else { return }

    let submitted = password.trimmingCharacters(in: .whitespacesAndNewlines)
    guard !submitted.isEmpty else { return }

    isUnlockingWithPassword = true
    Task {
      await appState.unlockAppWithPassword(submitted)
      if case .unlocked = appState.localLockStatus {
        password = ""
      }
      isUnlockingWithPassword = false
    }
  }

  private func unlockWithBiometrics() {
    guard isBiometricAvailable, !isLockedOut else { return }
    guard !isUnlockingWithBiometrics else { return }

    isUnlockingWithBiometrics = true
    autoPrompt.markUsed()
    lastTryMissed = false
    Task {
      let outcome = await appState.unlockAppWithBiometrics()
      isUnlockingWithBiometrics = false
      guard !isUnlocked else { return }
      // The sensor may have locked itself out.
      biometry = BiometricAuthService.readyBiometry()
      guard outcome != .cancelled else { return }
      misses += 1
      lastTryMissed = true
      if !reduceMotion {
        withAnimation(.linear(duration: 0.3)) { shakes += 1 }
      }
    }
  }
}

private extension VerticalAlignment {
  private enum LockEntry: AlignmentID {
    static func defaultValue(in context: ViewDimensions) -> CGFloat { context[VerticalAlignment.center] }
  }
  /// The middle of the lock screen's ring or password field, whatever is written under it.
  static let lockEntry = VerticalAlignment(LockEntry.self)
}

/// The plain style fades a disabled button, and this one is disabled while it shows the tick.
private struct LockRingButtonStyle: ButtonStyle {
  func makeBody(configuration: Configuration) -> some View {
    configuration.label
      .opacity(configuration.isPressed ? 0.7 : 1)
  }
}

/// One small side-to-side shake per whole step of `animatableData`.
private struct LockShake: GeometryEffect {
  var animatableData: CGFloat

  func effectValue(size: CGSize) -> ProjectionTransform {
    ProjectionTransform(CGAffineTransform(translationX: 5 * sin(animatableData * .pi * 4), y: 0))
  }
}

private struct MetricTile: View {
  let title: String
  let value: String
  let tint: Color

  var body: some View {
    VStack(alignment: .leading, spacing: 6) {
      Text(title)
        .font(SerenityType.caption)
        .foregroundStyle(.secondary)
      Text(value)
        .font(SerenityType.scaledSystem(size: 24, weight: .bold, design: .rounded))
    }
    .padding(14)
    .frame(maxWidth: .infinity, alignment: .leading)
    .background(.regularMaterial, in: RoundedRectangle(cornerRadius: 12, style: .continuous))
    .overlay(
      RoundedRectangle(cornerRadius: 12, style: .continuous)
        .stroke(tint.opacity(0.32), lineWidth: 1)
    )
  }
}

private struct GlobalSearchSheet: View {
  @EnvironmentObject private var appState: AppState
  @Environment(\.serenityCompactLayout) private var compactLayout
  @FocusState private var queryFocused: Bool
  @State private var highlightedResultID: String?
  @State private var keyMonitor: Any?

  private var queryBinding: Binding<String> {
    Binding(
      get: { appState.globalSearchQuery },
      set: { appState.setGlobalSearchQuery($0) }
    )
  }

  private var hasSearchQuery: Bool {
    !appState.globalSearchQuery.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
  }

  private var displayedResults: [GlobalSearchResult] {
    Array(appState.globalSearchResults.prefix(40))
  }

  private var groupedResults: [(GlobalSearchResultType, [GlobalSearchResult])] {
    GlobalSearchResultType.allCases.compactMap { type in
      let matches = displayedResults.filter { $0.type == type }
      guard !matches.isEmpty else { return nil }
      return (type, matches)
    }
  }

  var body: some View {
    VStack(alignment: .leading, spacing: 14) {
      HStack {
        Label("Global Search", systemImage: "magnifyingglass")
          .font(SerenityType.sectionTitle)
        Spacer()
        if compactLayout {
          // The shortcut chip means nothing without a keyboard; a phone sheet
          // needs a dismiss control instead.
          Button("Done") {
            appState.closeGlobalSearch()
          }
          .buttonStyle(SerenitySecondaryButtonStyle())
        } else {
          Text("Cmd+K")
            .font(SerenityType.caption)
            .foregroundStyle(SerenityPalette.textSecondary)
            .padding(.horizontal, 8)
            .padding(.vertical, 4)
            .background(SerenityPalette.innerCardBackground, in: Capsule())
        }
      }

      HStack(spacing: 8) {
        Image(systemName: "magnifyingglass")
          .foregroundStyle(SerenityPalette.textSecondary)
        TextField("Search tasks, projects, journal, or goals", text: queryBinding)
          .textFieldStyle(.plain)
          .font(SerenityType.scaledSystem(size: 16, weight: .regular))
          .focused($queryFocused)
      }
      .padding(.horizontal, 14)
      .padding(.vertical, 12)
      .background(SerenityPalette.panelBackgroundRaised, in: RoundedRectangle(cornerRadius: 14, style: .continuous))
      .overlay(
        RoundedRectangle(cornerRadius: 14, style: .continuous)
          .stroke(SerenityPalette.thinBorder, lineWidth: 1)
      )

      if !hasSearchQuery {
        ContentUnavailableView(
          "Start typing to search",
          systemImage: "text.magnifyingglass",
          description: Text("Use keywords, tags, project names, or journal terms.")
        )
        .frame(maxWidth: .infinity, maxHeight: .infinity)
      } else if appState.globalSearchResults.isEmpty {
        ContentUnavailableView(
          "No matches found",
          systemImage: "magnifyingglass",
          description: Text("Try fewer keywords or a broader term.")
        )
        .frame(maxWidth: .infinity, maxHeight: .infinity)
      } else {
        ScrollView {
          VStack(alignment: .leading, spacing: 14) {
            ForEach(groupedResults, id: \.0.id) { type, results in
              VStack(alignment: .leading, spacing: 8) {
                Text(type.title.uppercased())
                  .font(SerenityType.caption.weight(.semibold))
                  .foregroundStyle(SerenityPalette.textSecondary)
                ForEach(results) { result in
                  Button {
                    appState.selectGlobalSearchResult(result)
                  } label: {
                    GlobalSearchResultRow(
                      result: result,
                      isHighlighted: highlightedResultID == result.id
                    )
                  }
                  .buttonStyle(.plain)
                  .hoverCursor(.pointingHand)
                  .onHover { isHovering in
                    guard isHovering else { return }
                    highlightedResultID = result.id
                  }
                }
              }
            }
          }
          .frame(maxWidth: .infinity, alignment: .leading)
        }
      }
    }
    .padding(20)
    .serenityDesktopSheetSize(minWidth: 760, minHeight: 560)
    .background(SerenityPalette.windowBackground)
    .onAppear {
      queryFocused = true
      syncHighlightedResult()
      installKeyMonitor()
    }
    .onDisappear {
      removeKeyMonitor()
    }
    .onChange(of: appState.globalSearchResults) { _, _ in
      syncHighlightedResult()
    }
    .onChange(of: appState.globalSearchQuery) { _, _ in
      syncHighlightedResult()
    }
    .onSubmit(of: .text) {
      openHighlightedResult()
    }
  }

  private func syncHighlightedResult() {
    guard hasSearchQuery else {
      highlightedResultID = nil
      return
    }

    guard !displayedResults.isEmpty else {
      highlightedResultID = nil
      return
    }

    if let highlightedResultID,
       displayedResults.contains(where: { $0.id == highlightedResultID }) {
      return
    }

    highlightedResultID = displayedResults.first?.id
  }

  private func moveHighlightedResult(step: Int) {
    guard !displayedResults.isEmpty else {
      highlightedResultID = nil
      return
    }

    guard let selectedResultID = highlightedResultID,
          let currentIndex = displayedResults.firstIndex(where: { $0.id == selectedResultID }) else {
      highlightedResultID = step >= 0 ? displayedResults.first?.id : displayedResults.last?.id
      return
    }

    let nextIndex = (currentIndex + step + displayedResults.count) % displayedResults.count
    highlightedResultID = displayedResults[nextIndex].id
  }

  private func openHighlightedResult() {
    guard let result =
      displayedResults.first(where: { $0.id == highlightedResultID }) ?? displayedResults.first else {
      return
    }

    appState.selectGlobalSearchResult(result)
  }

  private func installKeyMonitor() {
#if os(macOS)
    removeKeyMonitor()
    keyMonitor = NSEvent.addLocalMonitorForEvents(matching: .keyDown) { event in
      handleKeyDown(event)
    }
#endif
  }

  private func removeKeyMonitor() {
#if os(macOS)
    guard let keyMonitor else { return }
    NSEvent.removeMonitor(keyMonitor)
    self.keyMonitor = nil
#endif
  }

#if os(macOS)
  private func handleKeyDown(_ event: NSEvent) -> NSEvent? {
    guard appState.isGlobalSearchPresented else { return event }
    guard event.modifierFlags.intersection([.command, .control, .option, .function]).isEmpty else {
      return event
    }

    switch event.keyCode {
    case 125: // Down arrow
      moveHighlightedResult(step: 1)
      return nil
    case 126: // Up arrow
      moveHighlightedResult(step: -1)
      return nil
    case 36: // Return
      openHighlightedResult()
      return nil
    case 53: // Escape
      appState.closeGlobalSearch()
      return nil
    default:
      return event
    }
  }
#endif
}

private struct GlobalSearchResultRow: View {
  let result: GlobalSearchResult
  let isHighlighted: Bool

  var body: some View {
    HStack(spacing: 10) {
      Image(systemName: result.type.systemImage)
        .foregroundStyle(SerenityPalette.accent)
        .frame(width: 18)

      VStack(alignment: .leading, spacing: 3) {
        Text(result.title)
          .font(SerenityType.bodyLarge.weight(.medium))
          .foregroundStyle(SerenityPalette.textPrimary)
          .lineLimit(1)
        Text(result.subtitle.isEmpty ? "No additional details" : result.subtitle)
          .font(SerenityType.caption)
          .foregroundStyle(SerenityPalette.textSecondary)
          .lineLimit(1)
      }

      Spacer()

      VStack(alignment: .trailing, spacing: 3) {
        Text(result.type.title)
          .font(SerenityType.caption.weight(.semibold))
          .foregroundStyle(SerenityPalette.textSecondary)
        Text(result.updatedAt.formatted(date: .abbreviated, time: .shortened))
          .font(SerenityType.caption)
          .foregroundStyle(SerenityPalette.textSecondary)
      }
    }
    .padding(.horizontal, 12)
    .padding(.vertical, 10)
    .background(
      (isHighlighted ? SerenityPalette.activeItemBackground.opacity(0.18) : SerenityPalette.panelBackground),
      in: RoundedRectangle(cornerRadius: 12, style: .continuous)
    )
    .overlay(
      RoundedRectangle(cornerRadius: 12, style: .continuous)
        .stroke(isHighlighted ? SerenityPalette.accent.opacity(0.45) : SerenityPalette.thinBorder, lineWidth: 1)
    )
  }
}

private struct HelpCenterArticle: Identifiable {
  let title: String
  let summary: String
  let keywords: [String]
  let shortcut: String?
  let section: AppSection?

  var id: String { title }
}

private struct HelpCenterFAQ: Identifiable {
  let question: String
  let answer: String
  let keywords: [String]

  var id: String { question }
}

private struct HelpCenterSheet: View {
  @EnvironmentObject private var appState: AppState
  @Environment(\.serenityCompactLayout) private var compactLayout
  @State private var query = ""

  private let articles: [HelpCenterArticle] = [
    HelpCenterArticle(
      title: "Search across everything",
      summary: "Find tasks, projects, journal entries, and goals from one place.",
      keywords: ["search", "global", "find", "lookup"],
      shortcut: "Cmd+K",
      section: nil
    ),
    HelpCenterArticle(
      title: "Manage tasks in ActionHub",
      summary: "Create, edit, complete, or bulk-update tasks and subtasks.",
      keywords: ["actionhub", "tasks", "subtasks", "bulk"],
      shortcut: nil,
      section: .actionHub
    ),
    HelpCenterArticle(
      title: "Plan your day",
      summary: "Review today's work from Home.",
      keywords: ["home", "today", "due", "overdue"],
      shortcut: nil,
      section: .home
    ),
    HelpCenterArticle(
      title: "Capture journal entries",
      summary: "Track reflections, moods, and tags in the Journal.",
      keywords: ["journal", "mood", "entry", "notes"],
      shortcut: nil,
      section: .journal
    ),
    HelpCenterArticle(
      title: "Track goal progress",
      summary: "Use Goals to monitor weekly and project targets.",
      keywords: ["goals", "progress", "target"],
      shortcut: nil,
      section: .goals
    ),
    HelpCenterArticle(
      title: "Configure integrations",
      summary: "Connect Google and GitHub providers and inspect sync health.",
      keywords: ["integrations", "google", "github", "sync"],
      shortcut: nil,
      section: .integrations
    ),
    HelpCenterArticle(
      title: "Review last week",
      summary: "Each Monday: last week against your usual one, findings with their evidence, and up to three changes for this week.",
      keywords: ["weekly", "review", "recap", "findings", "insights"],
      shortcut: nil,
      section: .review
    ),
    HelpCenterArticle(
      title: "Monitor AI cost center",
      summary: "Review token usage, estimated spend, model rates, and recent AI calls.",
      keywords: ["cost", "tokens", "usage", "ai", "billing", "pricing"],
      shortcut: nil,
      section: .settings
    ),
    HelpCenterArticle(
      title: "Security and backend settings",
      summary: "Manage auth, local lock, database diagnostics, and backend selection.",
      keywords: ["settings", "security", "database", "backend"],
      shortcut: nil,
      section: .settings
    ),
  ]

  private let faqs: [HelpCenterFAQ] = [
    HelpCenterFAQ(
      question: "How do I jump to results without using the mouse?",
      answer: "Open Global Search with Cmd+K, use Up/Down to move selection, Return to open, and Escape to close.",
      keywords: ["keyboard", "search", "navigation", "shortcuts"]
    ),
    HelpCenterFAQ(
      question: "Why is a search result not showing up?",
      answer: "Search indexes current tasks, projects, journal entries, and goals after data refreshes. Run Refresh Data if you recently changed records.",
      keywords: ["search", "index", "missing", "refresh"]
    ),
    HelpCenterFAQ(
      question: "How can I verify local database health?",
      answer: "Use Run Integrity Check in Troubleshooting Actions. The result appears in the Database section diagnostics.",
      keywords: ["database", "integrity", "health", "troubleshoot"]
    ),
    HelpCenterFAQ(
      question: "How do I recover from stale integration status?",
      answer: "Run Refresh Integrations, then open Integrations to review OAuth state and sync diagnostics.",
      keywords: ["integration", "google", "github", "diagnostics"]
    ),
  ]

  private var filteredArticles: [HelpCenterArticle] {
    let trimmed = query.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
    guard !trimmed.isEmpty else { return articles }

    return articles.filter { article in
      let haystack = [
        article.title,
        article.summary,
        article.shortcut ?? "",
        article.section?.title ?? "",
        article.keywords.joined(separator: " "),
      ]
        .joined(separator: " ")
        .lowercased()
      return haystack.contains(trimmed)
    }
  }

  private var filteredFAQs: [HelpCenterFAQ] {
    let trimmed = query.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
    guard !trimmed.isEmpty else { return faqs }

    return faqs.filter { faq in
      let haystack = [
        faq.question,
        faq.answer,
        faq.keywords.joined(separator: " "),
      ]
        .joined(separator: " ")
        .lowercased()
      return haystack.contains(trimmed)
    }
  }

  var body: some View {
    VStack(alignment: .leading, spacing: 14) {
      HStack {
        Label("Help Center", systemImage: "questionmark.circle")
          .font(SerenityType.sectionTitle)
        Spacer()
        if compactLayout {
          Button("Done") {
            appState.closeHelpCenter()
          }
          .buttonStyle(SerenitySecondaryButtonStyle())
        } else {
          Text("Cmd+/")
            .font(SerenityType.caption)
            .foregroundStyle(SerenityPalette.textSecondary)
            .padding(.horizontal, 8)
            .padding(.vertical, 4)
            .background(SerenityPalette.innerCardBackground, in: Capsule())
        }
      }

      HStack(spacing: 8) {
        Image(systemName: "magnifyingglass")
          .foregroundStyle(SerenityPalette.textSecondary)
        TextField("Search help topics", text: $query)
          .textFieldStyle(.plain)
      }
      .padding(.horizontal, 14)
      .padding(.vertical, 12)
      .background(SerenityPalette.panelBackgroundRaised, in: RoundedRectangle(cornerRadius: 14, style: .continuous))
      .overlay(
        RoundedRectangle(cornerRadius: 14, style: .continuous)
          .stroke(SerenityPalette.thinBorder, lineWidth: 1)
      )

      ScrollView {
        VStack(alignment: .leading, spacing: 14) {
          GroupBox("Quick Actions") {
            HStack(spacing: 8) {
              Button("Open Search") {
                appState.closeHelpCenter()
                appState.openGlobalSearch()
              }
              .buttonStyle(SerenitySecondaryButtonStyle())
              .hoverCursor(.pointingHand)

              Button("Go to ActionHub") {
                appState.setSection(.actionHub)
                appState.closeHelpCenter()
              }
              .buttonStyle(SerenitySecondaryButtonStyle())
              .hoverCursor(.pointingHand)

              Button("Quick Capture") {
                appState.closeHelpCenter()
                appState.focusQuickCapture()
              }
              .buttonStyle(SerenitySecondaryButtonStyle())
              .hoverCursor(.pointingHand)

              Button("Open Settings") {
                appState.setSection(.settings)
                appState.closeHelpCenter()
              }
              .buttonStyle(SerenitySecondaryButtonStyle())
              .hoverCursor(.pointingHand)
            }
            .padding(.top, 8)
          }

          GroupBox("Troubleshooting Actions") {
            HStack(spacing: 8) {
              Button("Refresh Data") {
                Task {
                  await appState.refreshCoreWorkflowData()
                  appState.showToast("Core data refreshed")
                }
              }
              .buttonStyle(SerenitySecondaryButtonStyle())
              .hoverCursor(.pointingHand)

              Button("Refresh Integrations") {
                Task {
                  await appState.refreshIntegrationDiagnostics()
                  appState.showToast("Integration diagnostics refreshed")
                }
              }
              .buttonStyle(SerenitySecondaryButtonStyle())
              .hoverCursor(.pointingHand)

              Button("Refresh AI Workflows") {
                Task {
                  await appState.refreshAIWorkflows()
                  appState.showToast("AI workflows refreshed")
                }
              }
              .buttonStyle(SerenitySecondaryButtonStyle())
              .hoverCursor(.pointingHand)

              Button("Run Integrity Check") {
                Task {
                  await appState.runDatabaseIntegrityCheck()
                }
              }
              .buttonStyle(SerenitySecondaryButtonStyle())
              .hoverCursor(.pointingHand)
            }
            .padding(.top, 8)
          }

          GroupBox("Keyboard Shortcuts") {
            VStack(alignment: .leading, spacing: 8) {
              HelpShortcutRow(action: "Global Search", shortcut: "Cmd+K")
              HelpShortcutRow(action: "Find in List", shortcut: "Cmd+F")
              HelpShortcutRow(action: "Help Center", shortcut: "Cmd+/")
              HelpShortcutRow(action: "Quick Capture", shortcut: "Cmd+Shift+N")
              HelpShortcutRow(action: "Capture (in the capture field)", shortcut: "Cmd+Return")
              HelpShortcutRow(action: "Switch section", shortcut: "Cmd+1 … Cmd+9")
              HelpShortcutRow(action: "Settings", shortcut: "Cmd+,")
            }
            .padding(.top, 8)
          }

          GroupBox("Frequently Asked Questions") {
            VStack(alignment: .leading, spacing: 10) {
              if filteredFAQs.isEmpty {
                Text("No FAQ entries matched your search.")
                  .foregroundStyle(SerenityPalette.textSecondary)
              } else {
                ForEach(filteredFAQs) { faq in
                  HelpFAQRow(faq: faq)
                }
              }
            }
            .padding(.top, 8)
          }

          GroupBox("Guides") {
            VStack(alignment: .leading, spacing: 10) {
              if filteredArticles.isEmpty {
                Text("No help topics matched your search.")
                  .foregroundStyle(SerenityPalette.textSecondary)
              } else {
                ForEach(filteredArticles) { article in
                  HelpArticleRow(article: article) {
                    guard let section = article.section else { return }
                    appState.setSection(section)
                    appState.closeHelpCenter()
                  }
                }
              }
            }
            .padding(.top, 8)
          }
        }
      }
    }
    .padding(20)
    .serenityDesktopSheetSize(minWidth: 760, minHeight: 560)
    .background(SerenityPalette.windowBackground)
  }
}

private struct HelpFAQRow: View {
  let faq: HelpCenterFAQ

  var body: some View {
    VStack(alignment: .leading, spacing: 6) {
      Text(faq.question)
        .font(SerenityType.bodyLarge.weight(.semibold))
      Text(faq.answer)
        .font(SerenityType.body)
        .foregroundStyle(SerenityPalette.textSecondary)
    }
    .padding(.horizontal, 12)
    .padding(.vertical, 10)
    .background(SerenityPalette.panelBackground, in: RoundedRectangle(cornerRadius: 12, style: .continuous))
    .overlay(
      RoundedRectangle(cornerRadius: 12, style: .continuous)
        .stroke(SerenityPalette.thinBorder, lineWidth: 1)
    )
  }
}

private struct HelpShortcutRow: View {
  let action: String
  let shortcut: String

  var body: some View {
    HStack {
      Text(action)
      Spacer()
      Text(shortcut)
        .font(SerenityType.caption.weight(.semibold))
        .foregroundStyle(SerenityPalette.textSecondary)
        .padding(.horizontal, 8)
        .padding(.vertical, 4)
        .background(SerenityPalette.innerCardBackground, in: Capsule())
    }
  }
}

private struct HelpArticleRow: View {
  let article: HelpCenterArticle
  let openAction: () -> Void

  var body: some View {
    HStack(alignment: .top, spacing: 10) {
      Image(systemName: article.section?.systemImage ?? "info.circle")
        .frame(width: 18)
        .foregroundStyle(SerenityPalette.accent)

      VStack(alignment: .leading, spacing: 3) {
        Text(article.title)
          .font(SerenityType.bodyLarge.weight(.medium))
        Text(article.summary)
          .font(SerenityType.body)
          .foregroundStyle(SerenityPalette.textSecondary)
      }

      Spacer()

      if let shortcut = article.shortcut {
        Text(shortcut)
          .font(SerenityType.caption)
          .foregroundStyle(SerenityPalette.textSecondary)
      }

      if article.section != nil {
        Button("Open", action: openAction)
          .buttonStyle(SerenitySecondaryButtonStyle())
          .hoverCursor(.pointingHand)
      }
    }
    .padding(.horizontal, 12)
    .padding(.vertical, 10)
    .background(SerenityPalette.panelBackground, in: RoundedRectangle(cornerRadius: 12, style: .continuous))
    .overlay(
      RoundedRectangle(cornerRadius: 12, style: .continuous)
        .stroke(SerenityPalette.thinBorder, lineWidth: 1)
    )
  }
}

private struct DueDateSelectionField: View {
  @Binding var selection: Date
  @State private var showingPopover = false

  var body: some View {
    Button {
      showingPopover.toggle()
    } label: {
      HStack(spacing: 8) {
        Image(systemName: "calendar")
          .foregroundStyle(SerenityPalette.accent)

        Text(selection.formatted(date: .abbreviated, time: .shortened))
          .font(SerenityType.body)
          .foregroundStyle(SerenityPalette.textPrimary)
          .lineLimit(1)

        Spacer(minLength: 0)

        Image(systemName: "chevron.down")
          .font(SerenityType.scaledSystem(size: 10, weight: .semibold))
          .foregroundStyle(SerenityPalette.textSecondary)
      }
      .padding(.horizontal, 12)
      .padding(.vertical, 9)
      .frame(minWidth: 220, alignment: .leading)
      .background(SerenityPalette.inputBackground, in: RoundedRectangle(cornerRadius: 12, style: .continuous))
      .overlay(
        RoundedRectangle(cornerRadius: 12, style: .continuous)
          .stroke(SerenityPalette.thinBorder, lineWidth: 1)
      )
    }
    .buttonStyle(.plain)
    .hoverCursor(.pointingHand)
    .popover(isPresented: $showingPopover, arrowEdge: .bottom) {
      DueDateCalendarPopover(selection: $selection, isPresented: $showingPopover)
        .padding(12)
        .frame(width: 334)
    }
  }
}

private struct DueDateCalendarPopover: View {
  @Environment(\.serenityCompactLayout) private var compactLayout
  @Binding var selection: Date
  @Binding var isPresented: Bool
  @State private var visibleMonth: Date

  init(selection: Binding<Date>, isPresented: Binding<Bool>) {
    _selection = selection
    _isPresented = isPresented
    _visibleMonth = State(initialValue: Calendar.current.startOfMonth(for: selection.wrappedValue))
  }

  private let columns = Array(repeating: GridItem(.flexible(), spacing: 6), count: 7)

  private var weekdaySymbols: [String] {
    Calendar.current.orderedVeryShortStandaloneWeekdaySymbols()
  }

  private var gridDates: [Date] {
    Calendar.current.monthGridDates(for: visibleMonth)
  }

  var body: some View {
    VStack(alignment: .leading, spacing: 12) {
      HStack(spacing: 8) {
        Button {
          shiftMonth(by: -1)
        } label: {
          Image(systemName: "chevron.left")
            .font(SerenityType.scaledSystem(size: 11, weight: .semibold))
            .frame(width: 24, height: 24)
        }
        .buttonStyle(SerenitySecondaryButtonStyle())
          .hoverCursor(.pointingHand)

        Text(visibleMonth.formatted(.dateTime.month(.wide).year()))
          .font(SerenityType.bodyLarge.weight(.semibold))
          .frame(maxWidth: .infinity)

        Button {
          shiftMonth(by: 1)
        } label: {
          Image(systemName: "chevron.right")
            .font(SerenityType.scaledSystem(size: 11, weight: .semibold))
            .frame(width: 24, height: 24)
        }
        .buttonStyle(SerenitySecondaryButtonStyle())
          .hoverCursor(.pointingHand)
      }

      HStack(spacing: 6) {
        ForEach(Array(weekdaySymbols.enumerated()), id: \.offset) { _, symbol in
          Text(symbol)
            .font(SerenityType.caption)
            .foregroundStyle(SerenityPalette.textSecondary)
            .frame(maxWidth: .infinity)
        }
      }
      .padding(.horizontal, 2)

      LazyVGrid(columns: columns, spacing: 6) {
        ForEach(gridDates, id: \.self) { date in
          dueDateCell(date)
        }
      }

      Divider()
        .overlay(SerenityPalette.thinBorder)

      HStack(spacing: 10) {
        Text("Time")
          .font(SerenityType.caption)
          .foregroundStyle(SerenityPalette.textSecondary)

        DatePicker("", selection: $selection, displayedComponents: .hourAndMinute)
          .labelsHidden()
      }

      HStack(spacing: 8) {
        quickTimeButton("9:00", hour: 9, minute: 0)
        quickTimeButton("13:00", hour: 13, minute: 0)
        quickTimeButton("17:30", hour: 17, minute: 30)
      }

      HStack {
        Button("Today") {
          let today = Date()
          visibleMonth = Calendar.current.startOfMonth(for: today)
          selectDay(today)
        }
        .buttonStyle(SerenitySecondaryButtonStyle())
          .hoverCursor(.pointingHand)

        Spacer()

        Button("Done") {
          isPresented = false
        }
        .buttonStyle(SerenityPrimaryButtonStyle())
          .hoverCursor(.pointingHand)
      }
      .padding(.top, 2)
    }
    .onChange(of: selection) { _, newValue in
      if !Calendar.current.isDate(newValue, equalTo: visibleMonth, toGranularity: .month) {
        visibleMonth = Calendar.current.startOfMonth(for: newValue)
      }
    }
  }

  private func dueDateCell(_ date: Date) -> some View {
    let calendar = Calendar.current
    let day = calendar.startOfDay(for: date)
    let selectedDay = calendar.startOfDay(for: selection)
    let isSelected = calendar.isDate(day, inSameDayAs: selectedDay)
    let isToday = calendar.isDateInToday(day)
    let isInVisibleMonth = calendar.isDate(day, equalTo: visibleMonth, toGranularity: .month)

    return Button {
      selectDay(day)
    } label: {
      Text("\(calendar.component(.day, from: day))")
        .font(SerenityType.bodyMedium.weight(isSelected ? .semibold : .regular))
        .foregroundStyle(isSelected ? SerenityPalette.textOnInteractiveSurface : SerenityPalette.textPrimary)
        .frame(maxWidth: .infinity, minHeight: compactLayout ? SerenityTouchMetrics.minimumTarget : 30)
        .background(
          (isSelected ? SerenityPalette.activeItemBackground : SerenityPalette.innerCardBackground.opacity(0.45)),
          in: RoundedRectangle(cornerRadius: 8, style: .continuous)
        )
        .overlay(
          RoundedRectangle(cornerRadius: 8, style: .continuous)
            .stroke(
              isToday ? SerenityPalette.accent.opacity(0.65) : (isSelected ? SerenityPalette.border : SerenityPalette.thinBorder),
              lineWidth: 1
            )
        )
        .opacity(isInVisibleMonth ? 1 : 0.42)
    }
    .buttonStyle(.plain)
    .hoverCursor(.pointingHand)
  }

  private func selectDay(_ day: Date) {
    let calendar = Calendar.current
    let time = calendar.dateComponents([.hour, .minute, .second], from: selection)
    var components = calendar.dateComponents([.year, .month, .day], from: day)
    components.hour = time.hour ?? 9
    components.minute = time.minute ?? 0
    components.second = time.second ?? 0
    selection = calendar.date(from: components) ?? day
    visibleMonth = calendar.startOfMonth(for: day)
  }

  private func shiftMonth(by value: Int) {
    guard let shifted = Calendar.current.date(byAdding: .month, value: value, to: visibleMonth) else { return }
    visibleMonth = Calendar.current.startOfMonth(for: shifted)
  }

  private func quickTimeButton(_ label: String, hour: Int, minute: Int) -> some View {
    Button(label) {
      selection = Calendar.current.date(bySettingHour: hour, minute: minute, second: 0, of: selection) ?? selection
    }
    .buttonStyle(SerenitySecondaryButtonStyle())
      .hoverCursor(.pointingHand)
  }
}

private struct TaskMarkdownDescriptionField: View {
  @Binding var text: String
  var minHeight: CGFloat = 132
  @FocusState private var isFocused: Bool

  var body: some View {
    VStack(alignment: .leading, spacing: 8) {
      HStack(spacing: 8) {
        Text("Description")
          .font(SerenityType.caption.weight(.semibold))
          .foregroundStyle(SerenityPalette.textSecondary)

        Spacer(minLength: 0)

        Label("Markdown", systemImage: "text.badge.checkmark")
          .font(SerenityType.caption)
          .foregroundStyle(SerenityPalette.textSecondary)
      }

      ZStack(alignment: .topLeading) {
        TextEditor(text: $text)
          .font(SerenityType.body)
          .foregroundStyle(SerenityPalette.textPrimary)
          .focused($isFocused)
          .serenityTextArea(minHeight: minHeight)

        if text.isEmpty && !isFocused {
          Text("Description (optional)")
            .font(SerenityType.body)
            .foregroundStyle(SerenityPalette.textSecondary.opacity(0.76))
            .padding(.horizontal, 14)
            .padding(.vertical, 14)
            .allowsHitTesting(false)
        }
      }

      if !text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
        VStack(alignment: .leading, spacing: 8) {
          Text("Preview")
            .font(SerenityType.caption.weight(.semibold))
            .foregroundStyle(SerenityPalette.textSecondary)

          GitHubFlavoredMarkdownView(markdown: text)
            .padding(12)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(SerenityPalette.innerCardBackground, in: RoundedRectangle(cornerRadius: 12, style: .continuous))
            .overlay(
              RoundedRectangle(cornerRadius: 12, style: .continuous)
                .stroke(SerenityPalette.thinBorder, lineWidth: 1)
            )
        }
      }
    }
  }
}

private struct GitHubFlavoredMarkdownView: View {
  let markdown: String
  var compact = false

  private var blocks: [TaskMarkdownBlock] {
    TaskMarkdownParser.parse(markdown)
  }

  var body: some View {
    VStack(alignment: .leading, spacing: compact ? 5 : 8) {
      ForEach(Array(blocks.enumerated()), id: \.offset) { _, block in
        blockView(block)
      }
    }
    .frame(maxWidth: .infinity, alignment: .leading)
  }

  @ViewBuilder
  private func blockView(_ block: TaskMarkdownBlock) -> some View {
    switch block {
    case .heading(let level, let text):
      Text(TaskMarkdownParser.inlineAttributedString(text))
        .font(headingFont(level: level))
        .foregroundStyle(SerenityPalette.textPrimary)
        .lineLimit(compact ? 2 : nil)
        .padding(.top, compact ? 0 : headingTopPadding(level: level))

    case .paragraph(let text):
      Text(TaskMarkdownParser.inlineAttributedString(text))
        .font(SerenityType.body)
        .foregroundStyle(SerenityPalette.textSecondary)
        .lineLimit(compact ? 3 : nil)
        .fixedSize(horizontal: false, vertical: true)

    case .unorderedListItem(let text):
      unorderedListRow(text)

    case .orderedListItem(let number, let text):
      HStack(alignment: .top, spacing: 8) {
        Text("\(number).")
          .font(SerenityType.caption.weight(.semibold))
          .foregroundStyle(SerenityPalette.textSecondary)
          .frame(width: 24, alignment: .trailing)
          .padding(.top, 1)
        Text(TaskMarkdownParser.inlineAttributedString(text))
          .font(SerenityType.body)
          .foregroundStyle(SerenityPalette.textSecondary)
          .lineLimit(compact ? 2 : nil)
          .fixedSize(horizontal: false, vertical: true)
      }

    case .taskListItem(let completed, let text):
      HStack(alignment: .top, spacing: 8) {
        SerenityCheckbox(isOn: completed, size: 13)
          .padding(.top, 3)
        Text(TaskMarkdownParser.inlineAttributedString(text))
          .font(SerenityType.body)
          .foregroundStyle(SerenityPalette.textSecondary)
          .strikethrough(completed)
          .lineLimit(compact ? 2 : nil)
          .fixedSize(horizontal: false, vertical: true)
      }

    case .blockquote(let text):
      HStack(alignment: .top, spacing: 10) {
        RoundedRectangle(cornerRadius: 2)
          .fill(SerenityPalette.accent.opacity(0.55))
          .frame(width: 3)
        GitHubFlavoredMarkdownView(markdown: text, compact: compact)
      }

    case .image(let image):
      MarkdownRemoteImage(image: image, compact: compact)

    case .table(let table):
      markdownTable(table)

    case .disclosure(let disclosure):
      MarkdownDisclosureSection(disclosure: disclosure, compact: compact)

    case .codeBlock(let text):
      Text(verbatim: text)
        .font(SerenityType.scaledSystem(size: 13, weight: .regular, design: .monospaced))
        .foregroundStyle(SerenityPalette.textPrimary)
        .lineLimit(compact ? 4 : nil)
        .padding(10)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(SerenityPalette.inputBackground, in: RoundedRectangle(cornerRadius: 8, style: .continuous))
        .overlay(
          RoundedRectangle(cornerRadius: 8, style: .continuous)
            .stroke(SerenityPalette.thinBorder, lineWidth: 1)
        )

    case .divider:
      Rectangle()
        .fill(SerenityPalette.thinBorder)
        .frame(height: 1)
        .padding(.vertical, compact ? 1 : 4)
    }
  }

  private func unorderedListRow(_ text: String) -> some View {
    HStack(alignment: .top, spacing: 8) {
      Circle()
        .fill(SerenityPalette.textSecondary)
        .frame(width: 5, height: 5)
        .padding(.top, SerenityType.scaledSize(8))
      Text(TaskMarkdownParser.inlineAttributedString(text))
        .font(SerenityType.body)
        .foregroundStyle(SerenityPalette.textSecondary)
        .lineLimit(compact ? 2 : nil)
        .fixedSize(horizontal: false, vertical: true)
    }
  }

  private func headingFont(level: Int) -> Font {
    switch level {
    case 1:
      return compact ? SerenityType.bodyLarge.weight(.semibold) : SerenityType.sectionTitle
    case 2:
      return SerenityType.bodyLarge.weight(.semibold)
    default:
      return SerenityType.bodyMedium.weight(.semibold)
    }
  }

  private func markdownTable(_ table: TaskMarkdownTable) -> some View {
    ScrollView(.horizontal, showsIndicators: !compact) {
      Grid(alignment: .leading, horizontalSpacing: 0, verticalSpacing: 0) {
        GridRow {
          ForEach(Array(table.headers.enumerated()), id: \.offset) { index, header in
            tableCell(header, column: index, alignment: table.alignments[safe: index] ?? .leading, isHeader: true)
          }
        }

        ForEach(Array(table.rows.enumerated()), id: \.offset) { _, row in
          GridRow {
            ForEach(Array(table.headers.indices), id: \.self) { index in
              tableCell(
                row[safe: index] ?? "",
                column: index,
                alignment: table.alignments[safe: index] ?? .leading,
                isHeader: false
              )
            }
          }
        }
      }
      .clipShape(RoundedRectangle(cornerRadius: 8, style: .continuous))
      .overlay(
        RoundedRectangle(cornerRadius: 8, style: .continuous)
          .stroke(SerenityPalette.thinBorder, lineWidth: 1)
      )
    }
  }

  private func tableCell(_ text: String, column: Int, alignment: TaskMarkdownTableAlignment, isHeader: Bool) -> some View {
    Text(TaskMarkdownParser.inlineAttributedString(text))
      .font(isHeader ? SerenityType.caption.weight(.semibold) : SerenityType.body)
      .foregroundStyle(isHeader ? SerenityPalette.textPrimary : SerenityPalette.textSecondary)
      .lineLimit(compact ? 2 : nil)
      .multilineTextAlignment(alignment.textAlignment)
      .fixedSize(horizontal: false, vertical: true)
      .padding(.horizontal, 10)
      .padding(.vertical, isHeader ? 8 : 9)
      .frame(minWidth: compact ? 96 : 118, maxWidth: compact ? 180 : 240, alignment: alignment.frameAlignment)
      .background(isHeader ? SerenityPalette.inputBackground : SerenityPalette.innerCardBackground.opacity(column.isMultiple(of: 2) ? 0.72 : 0.46))
      .overlay(alignment: .trailing) {
        Rectangle()
          .fill(SerenityPalette.thinBorder)
          .frame(width: 1)
      }
      .overlay(alignment: .bottom) {
        Rectangle()
          .fill(SerenityPalette.thinBorder)
          .frame(height: 1)
      }
  }

  private func headingTopPadding(level: Int) -> CGFloat {
    level == 1 ? 4 : 2
  }
}

private struct MarkdownRemoteImage: View {
  let image: TaskMarkdownImage
  let compact: Bool

  var body: some View {
    if let url = URL(string: image.url), ["http", "https"].contains(url.scheme?.lowercased()) {
      AsyncImage(url: url) { phase in
        switch phase {
        case .empty:
          imagePlaceholder(label: image.altText.isEmpty ? "Loading image..." : image.altText)
        case .success(let loadedImage):
          loadedImage
            .resizable()
            .scaledToFit()
            .frame(maxWidth: .infinity)
            .frame(maxHeight: compact ? 140 : 320)
            .clipShape(RoundedRectangle(cornerRadius: 10, style: .continuous))
            .overlay(
              RoundedRectangle(cornerRadius: 10, style: .continuous)
                .stroke(SerenityPalette.thinBorder, lineWidth: 1)
            )
            .accessibilityLabel(image.altText.isEmpty ? "Markdown image" : image.altText)
        case .failure:
          imagePlaceholder(label: image.altText.isEmpty ? "Image could not be loaded" : image.altText)
        @unknown default:
          imagePlaceholder(label: image.altText.isEmpty ? "Image unavailable" : image.altText)
        }
      }
    } else {
      imagePlaceholder(label: image.altText.isEmpty ? image.url : image.altText)
    }
  }

  private func imagePlaceholder(label: String) -> some View {
    HStack(spacing: 8) {
      Image(systemName: "photo")
        .font(SerenityType.caption.weight(.semibold))
      Text(label)
        .font(SerenityType.body)
        .lineLimit(compact ? 2 : nil)
      Spacer(minLength: 0)
    }
    .foregroundStyle(SerenityPalette.textSecondary)
    .padding(12)
    .frame(maxWidth: .infinity, minHeight: compact ? 72 : 96, alignment: .leading)
    .background(SerenityPalette.inputBackground, in: RoundedRectangle(cornerRadius: 10, style: .continuous))
    .overlay(
      RoundedRectangle(cornerRadius: 10, style: .continuous)
        .stroke(SerenityPalette.thinBorder, lineWidth: 1)
    )
  }
}

private struct MarkdownDisclosureSection: View {
  let disclosure: TaskMarkdownDisclosure
  let compact: Bool

  @State private var isExpanded: Bool

  init(disclosure: TaskMarkdownDisclosure, compact: Bool) {
    self.disclosure = disclosure
    self.compact = compact
    _isExpanded = State(initialValue: disclosure.initiallyExpanded)
  }

  var body: some View {
    DisclosureGroup(isExpanded: $isExpanded) {
      GitHubFlavoredMarkdownView(markdown: disclosure.body, compact: compact)
        .padding(.top, 8)
        .frame(maxWidth: .infinity, alignment: .leading)
    } label: {
      Text(TaskMarkdownParser.inlineAttributedString(disclosure.summary))
        .font(SerenityType.bodyMedium.weight(.semibold))
        .foregroundStyle(SerenityPalette.textPrimary)
        .lineLimit(compact ? 2 : nil)
    }
    .padding(12)
    .background(SerenityPalette.inputBackground, in: RoundedRectangle(cornerRadius: 10, style: .continuous))
    .overlay(
      RoundedRectangle(cornerRadius: 10, style: .continuous)
        .stroke(SerenityPalette.thinBorder, lineWidth: 1)
    )
  }
}

private enum TaskMarkdownBlock {
  case heading(level: Int, text: String)
  case paragraph(String)
  case unorderedListItem(String)
  case orderedListItem(number: Int, text: String)
  case taskListItem(completed: Bool, text: String)
  case blockquote(String)
  case image(TaskMarkdownImage)
  case table(TaskMarkdownTable)
  case disclosure(TaskMarkdownDisclosure)
  case codeBlock(String)
  case divider
}

private struct TaskMarkdownImage {
  let altText: String
  let url: String
}

private struct TaskMarkdownTable {
  let headers: [String]
  let alignments: [TaskMarkdownTableAlignment]
  let rows: [[String]]
}

private struct TaskMarkdownDisclosure {
  let summary: String
  let body: String
  let initiallyExpanded: Bool
}

private enum TaskMarkdownTableAlignment {
  case leading
  case center
  case trailing

  var textAlignment: TextAlignment {
    switch self {
    case .leading:
      return .leading
    case .center:
      return .center
    case .trailing:
      return .trailing
    }
  }

  var frameAlignment: Alignment {
    switch self {
    case .leading:
      return .leading
    case .center:
      return .center
    case .trailing:
      return .trailing
    }
  }
}

private enum TaskMarkdownParser {
  static func parse(_ markdown: String) -> [TaskMarkdownBlock] {
    var blocks: [TaskMarkdownBlock] = []
    var paragraphLines: [String] = []
    var codeLines: [String] = []
    var insideCodeBlock = false
    let rawLines = markdown.components(separatedBy: .newlines)
    var index = 0

    func flushParagraph() {
      let paragraph = paragraphLines
        .map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
        .filter { !$0.isEmpty }
        .joined(separator: "\n")
      if !paragraph.isEmpty {
        blocks.append(.paragraph(paragraph))
      }
      paragraphLines.removeAll()
    }

    while index < rawLines.count {
      let rawLine = rawLines[index]
      let line = rawLine.trimmingCharacters(in: .whitespacesAndNewlines)

      if line.hasPrefix("```") {
        if insideCodeBlock {
          blocks.append(.codeBlock(codeLines.joined(separator: "\n")))
          codeLines.removeAll()
          insideCodeBlock = false
        } else {
          flushParagraph()
          insideCodeBlock = true
        }
        index += 1
        continue
      }

      if insideCodeBlock {
        codeLines.append(rawLine)
        index += 1
        continue
      }

      guard !line.isEmpty else {
        flushParagraph()
        index += 1
        continue
      }

      if let disclosure = disclosure(from: rawLines, startIndex: index) {
        flushParagraph()
        blocks.append(.disclosure(disclosure.value))
        index = disclosure.nextIndex
      } else if let blockquote = blockquote(from: rawLines, startIndex: index) {
        flushParagraph()
        blocks.append(.blockquote(blockquote.value))
        index = blockquote.nextIndex
      } else if let table = table(from: rawLines, startIndex: index) {
        flushParagraph()
        blocks.append(.table(table.value))
        index = table.nextIndex
      } else if let image = image(from: line) {
        flushParagraph()
        blocks.append(.image(image))
        index += 1
      } else if isDivider(line) {
        flushParagraph()
        blocks.append(.divider)
        index += 1
      } else if let heading = heading(from: line) {
        flushParagraph()
        blocks.append(.heading(level: heading.level, text: heading.text))
        index += 1
      } else if let task = taskListItem(from: line) {
        flushParagraph()
        blocks.append(.taskListItem(completed: task.completed, text: task.text))
        index += 1
      } else if let unordered = unorderedListItem(from: line) {
        flushParagraph()
        blocks.append(.unorderedListItem(unordered))
        index += 1
      } else if let ordered = orderedListItem(from: line) {
        flushParagraph()
        blocks.append(.orderedListItem(number: ordered.number, text: ordered.text))
        index += 1
      } else {
        paragraphLines.append(rawLine)
        index += 1
      }
    }

    if insideCodeBlock {
      blocks.append(.codeBlock(codeLines.joined(separator: "\n")))
    }
    flushParagraph()
    return blocks
  }

  static func shouldCollapseInTaskList(_ markdown: String) -> Bool {
    let trimmed = markdown.trimmingCharacters(in: .whitespacesAndNewlines)
    guard !trimmed.isEmpty else { return false }

    let lineCount = trimmed.components(separatedBy: .newlines).count
    if trimmed.count > 320 || lineCount > 6 {
      return true
    }

    let blocks = parse(trimmed)
    if blocks.count > 4 {
      return true
    }

    return blocks.contains { block in
      switch block {
      case .codeBlock, .disclosure, .image, .table:
        return true
      case .heading, .paragraph, .unorderedListItem, .orderedListItem, .taskListItem, .blockquote, .divider:
        return false
      }
    }
  }

  static func inlineAttributedString(_ markdown: String) -> AttributedString {
    var options = AttributedString.MarkdownParsingOptions()
    options.interpretedSyntax = .inlineOnlyPreservingWhitespace
    return (try? AttributedString(markdown: markdown, options: options)) ?? AttributedString(markdown)
  }

  private static func heading(from line: String) -> (level: Int, text: String)? {
    let hashes = line.prefix { $0 == "#" }
    guard (1...6).contains(hashes.count), line.dropFirst(hashes.count).hasPrefix(" ") else {
      return nil
    }
    let text = line.dropFirst(hashes.count).trimmingCharacters(in: .whitespacesAndNewlines)
    return (hashes.count, text)
  }

  private static func taskListItem(from line: String) -> (completed: Bool, text: String)? {
    for marker in ["- [ ] ", "* [ ] ", "+ [ ] "] where line.hasPrefix(marker) {
      return (false, String(line.dropFirst(marker.count)))
    }
    for marker in ["- [x] ", "* [x] ", "+ [x] ", "- [X] ", "* [X] ", "+ [X] "] where line.hasPrefix(marker) {
      return (true, String(line.dropFirst(marker.count)))
    }
    return nil
  }

  private static func unorderedListItem(from line: String) -> String? {
    for marker in ["- ", "* ", "+ "] where line.hasPrefix(marker) {
      return String(line.dropFirst(marker.count))
    }
    return nil
  }

  private static func orderedListItem(from line: String) -> (number: Int, text: String)? {
    guard let dotIndex = line.firstIndex(of: ".") else { return nil }
    let numberText = line[..<dotIndex]
    guard let number = Int(numberText) else { return nil }

    let remainder = line[line.index(after: dotIndex)...]
    guard remainder.hasPrefix(" ") else { return nil }
    return (number, remainder.trimmingCharacters(in: .whitespacesAndNewlines))
  }

  private static func isDivider(_ line: String) -> Bool {
    let characters = Set(line)
    return line.count >= 3 &&
      (characters == Set<Character>("-") || characters == Set<Character>("*") || characters == Set<Character>("_"))
  }

  private static func image(from line: String) -> TaskMarkdownImage? {
    guard line.hasPrefix("!["), line.hasSuffix(")") else { return nil }
    guard let closeBracket = line.firstIndex(of: "]") else { return nil }
    let openParen = line.index(after: closeBracket)
    guard openParen < line.endIndex, line[openParen] == "(" else { return nil }

    let altText = String(line[line.index(line.startIndex, offsetBy: 2)..<closeBracket])
    let urlStart = line.index(after: openParen)
    let urlEnd = line.index(before: line.endIndex)
    let url = line[urlStart..<urlEnd].trimmingCharacters(in: .whitespacesAndNewlines)
    guard !url.isEmpty else { return nil }
    return TaskMarkdownImage(altText: altText, url: url)
  }

  private static func blockquote(from rawLines: [String], startIndex: Int) -> (value: String, nextIndex: Int)? {
    guard rawLines[startIndex].trimmingCharacters(in: .whitespacesAndNewlines).hasPrefix(">") else {
      return nil
    }

    var quoteLines: [String] = []
    var index = startIndex
    while index < rawLines.count {
      let line = rawLines[index].trimmingCharacters(in: .whitespacesAndNewlines)
      guard line.hasPrefix(">") else { break }
      quoteLines.append(strippingBlockquoteMarker(from: line))
      index += 1
    }

    return (quoteLines.joined(separator: "\n"), index)
  }

  private static func strippingBlockquoteMarker(from line: String) -> String {
    guard line.hasPrefix(">") else { return line }
    var stripped = String(line.dropFirst())
    if stripped.hasPrefix(" ") {
      stripped.removeFirst()
    }
    return stripped
  }

  private static func disclosure(from rawLines: [String], startIndex: Int) -> (value: TaskMarkdownDisclosure, nextIndex: Int)? {
    let firstLine = rawLines[startIndex].trimmingCharacters(in: .whitespacesAndNewlines)
    guard firstLine.lowercased().hasPrefix("<details") else { return nil }

    var lines: [String] = []
    var index = startIndex
    var foundClosingTag = false
    while index < rawLines.count {
      lines.append(rawLines[index])
      if rawLines[index].range(of: "</details>", options: [.caseInsensitive]) != nil {
        foundClosingTag = true
        index += 1
        break
      }
      index += 1
    }

    let rawDisclosure = lines.joined(separator: "\n")
    let initiallyExpanded = firstLine.range(of: "open", options: [.caseInsensitive]) != nil
    let contentAfterOpeningTag = removingOpeningDetailsTag(from: rawDisclosure)
    let contentWithoutClosingTag = removingClosingDetailsTag(from: contentAfterOpeningTag, foundClosingTag: foundClosingTag)
    let extracted = extractingSummary(from: contentWithoutClosingTag)
    let summary = extracted.summary.trimmingCharacters(in: .whitespacesAndNewlines)
    let body = extracted.body.trimmingCharacters(in: .whitespacesAndNewlines)

    return (
      TaskMarkdownDisclosure(
        summary: summary.isEmpty ? "Details" : summary,
        body: body,
        initiallyExpanded: initiallyExpanded
      ),
      index
    )
  }

  private static func removingOpeningDetailsTag(from text: String) -> String {
    guard
      let start = text.range(of: "<details", options: [.caseInsensitive]),
      let close = text[start.lowerBound...].firstIndex(of: ">")
    else {
      return text
    }

    var result = text
    result.removeSubrange(start.lowerBound...close)
    return result
  }

  private static func removingClosingDetailsTag(from text: String, foundClosingTag: Bool) -> String {
    guard
      foundClosingTag,
      let range = text.range(of: "</details>", options: [.caseInsensitive])
    else {
      return text
    }

    var result = text
    result.removeSubrange(range)
    return result
  }

  private static func extractingSummary(from text: String) -> (summary: String, body: String) {
    guard
      let openingRange = text.range(of: "<summary>", options: [.caseInsensitive]),
      let closingRange = text.range(of: "</summary>", options: [.caseInsensitive])
    else {
      return ("Details", text)
    }

    let summary = String(text[openingRange.upperBound..<closingRange.lowerBound])
    let body = String(text[..<openingRange.lowerBound]) + String(text[closingRange.upperBound...])
    return (summary, body)
  }

  private static func table(from rawLines: [String], startIndex: Int) -> (value: TaskMarkdownTable, nextIndex: Int)? {
    guard startIndex + 1 < rawLines.count else { return nil }

    let headerLine = rawLines[startIndex].trimmingCharacters(in: .whitespacesAndNewlines)
    let separatorLine = rawLines[startIndex + 1].trimmingCharacters(in: .whitespacesAndNewlines)
    guard headerLine.contains("|"), isTableSeparatorRow(separatorLine) else { return nil }

    let headers = tableCells(from: headerLine)
    let alignments = tableAlignments(from: separatorLine)
    guard !headers.isEmpty, !headers.allSatisfy(\.isEmpty), alignments.count == headers.count else { return nil }

    var rows: [[String]] = []
    var index = startIndex + 2
    while index < rawLines.count {
      let line = rawLines[index].trimmingCharacters(in: .whitespacesAndNewlines)
      guard !line.isEmpty, line.contains("|"), !isTableSeparatorRow(line) else { break }
      rows.append(normalizedTableRow(tableCells(from: line), columnCount: headers.count))
      index += 1
    }

    return (
      TaskMarkdownTable(headers: headers, alignments: alignments, rows: rows),
      index
    )
  }

  private static func tableCells(from line: String) -> [String] {
    var content = line.trimmingCharacters(in: .whitespacesAndNewlines)
    if content.first == "|" {
      content.removeFirst()
    }
    if content.last == "|" {
      content.removeLast()
    }
    return content
      .split(separator: "|", omittingEmptySubsequences: false)
      .map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
  }

  private static func tableAlignments(from line: String) -> [TaskMarkdownTableAlignment] {
    tableCells(from: line).map { cell in
      let trimmed = cell.trimmingCharacters(in: .whitespacesAndNewlines)
      if trimmed.hasPrefix(":"), trimmed.hasSuffix(":") {
        return .center
      }
      if trimmed.hasSuffix(":") {
        return .trailing
      }
      return .leading
    }
  }

  private static func isTableSeparatorRow(_ line: String) -> Bool {
    let cells = tableCells(from: line)
    guard !cells.isEmpty else { return false }
    return cells.allSatisfy { cell in
      let trimmed = cell.trimmingCharacters(in: .whitespacesAndNewlines)
      let dashCount = trimmed.filter { $0 == "-" }.count
      let allowed = trimmed.allSatisfy { $0 == "-" || $0 == ":" }
      return allowed && dashCount >= 3
    }
  }

  private static func normalizedTableRow(_ cells: [String], columnCount: Int) -> [String] {
    if cells.count == columnCount {
      return cells
    }
    if cells.count > columnCount {
      return Array(cells.prefix(columnCount))
    }
    return cells + Array(repeating: "", count: columnCount - cells.count)
  }
}

private extension Collection {
  subscript(safe index: Index) -> Element? {
    indices.contains(index) ? self[index] : nil
  }
}

struct TaskEditorDraft: Equatable, Identifiable {
  let original: TaskEntity
  var title: String
  var description: String
  var priority: TaskPriority
  var hasDueDate: Bool
  var dueDate: Date
  var selectedProjectID: String
  var tags: [String]
  var tagInputText = ""
  var subtasks: [TaskSubtask]
  var subtaskInputText = ""
  var repeatRule: RepeatRule
  var repeatInterval: Int

  var id: String { original.id }

  /// Flattens `TaskRecurringPattern` into something a picker can bind to.
  enum RepeatRule: String, CaseIterable, Identifiable, Hashable {
    case never
    case daily
    case weekly
    case monthly
    case customDays

    var id: String { rawValue }

    var title: String {
      switch self {
      case .never:
        return "Never"
      case .daily:
        return "Daily"
      case .weekly:
        return "Weekly"
      case .monthly:
        return "Monthly"
      case .customDays:
        return "Every N days"
      }
    }

    init(_ pattern: TaskRecurringPattern?) {
      switch pattern?.type {
      case .none:
        self = .never
      case .daily:
        self = .daily
      case .weekly:
        self = .weekly
      case .monthly:
        self = .monthly
      case .custom:
        self = .customDays
      }
    }

    var recurringType: RecurringType? {
      switch self {
      case .never:
        return nil
      case .daily:
        return .daily
      case .weekly:
        return .weekly
      case .monthly:
        return .monthly
      case .customDays:
        return .custom
      }
    }
  }

  var savedRecurrence: TaskRecurringPattern? {
    guard let type = repeatRule.recurringType else { return nil }
    return TaskRecurringPattern(
      type: type,
      interval: repeatRule == .customDays ? max(repeatInterval, 1) : 1,
      endDate: original.recurring?.endDate,
      weekdaysOnly: repeatRule == .daily ? original.recurring?.weekdaysOnly : nil
    )
  }

  init(task: TaskEntity) {
    original = task
    title = task.title
    description = task.description ?? ""
    priority = task.priority
    hasDueDate = task.dueDate != nil
    dueDate = task.dueDate ?? Date()
    selectedProjectID = task.projectId ?? ""
    tags = TaskLength.shownTags(task.tags)
    subtasks = task.subtasks
    repeatRule = RepeatRule(task.recurring)
    repeatInterval = task.recurring?.interval ?? 2
  }

  var isDirty: Bool {
    title != original.title
      || description != (original.description ?? "")
      || priority != original.priority
      || (hasDueDate ? dueDate : nil) != original.dueDate
      || selectedProjectID != (original.projectId ?? "")
      || tags != TaskLength.shownTags(original.tags)
      || !tagInputText.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
      || subtasks != original.subtasks
      || !subtaskInputText.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
      || savedRecurrence != original.recurring
  }

  var savedTags: [String] {
    TaskLength.tags(tagsIncludingPendingInput(tags, input: tagInputText), minutes: TaskLength.chosenMinutes(in: original.tags))
  }

  var savedSubtasks: [TaskSubtask] {
    var values = subtasks
    let pending = subtaskInputText.trimmingCharacters(in: .whitespacesAndNewlines)
    if !pending.isEmpty {
      values.append(TaskSubtask(id: UUID().uuidString, title: pending, completed: false, order: values.count))
    }

    return values
      .filter { !$0.title.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty }
      .enumerated()
      .map { offset, subtask in
        var normalized = subtask
        normalized.title = subtask.title.trimmingCharacters(in: .whitespacesAndNewlines)
        normalized.order = offset
        return normalized
      }
  }
}

private func serenityChip(_ value: String, tint: Color = SerenityPalette.textSecondary) -> some View {
  Text(value)
    .font(SerenityType.caption)
    .foregroundStyle(tint)
    .padding(.horizontal, 10)
    .padding(.vertical, 4)
    .background(SerenityPalette.innerCardBackground, in: Capsule())
    .overlay(Capsule().stroke(SerenityPalette.thinBorder, lineWidth: 1))
}

/// The expanded task panel, shared by ActionHub's task list and Home's overview
/// so the two cannot drift apart.
/// Starts a focus session linked to the task, at the last length used.
private struct FocusOnTaskButton: View {
  let task: TaskEntity
  var showsTitle = false

  @EnvironmentObject private var appState: AppState

  var body: some View {
    if !task.completed {
      let focusing = appState.isFocusing(onTask: task.id)
      Group {
        if showsTitle {
          Button(action: start) {
            Label(focusing ? "Focusing" : "Focus on this", systemImage: focusing ? "timer.circle.fill" : "timer")
          }
          .buttonStyle(SerenitySecondaryButtonStyle())
        } else {
          Button(action: start) {
            Image(systemName: focusing ? "timer.circle.fill" : "timer")
              .font(SerenityType.scaledSystem(size: 13, weight: .medium))
              .foregroundStyle(focusing ? SerenityPalette.accent : SerenityPalette.textSecondary)
              .frame(width: 22, height: 22)
              .contentShape(Rectangle())
          }
          .buttonStyle(.plain)
        }
      }
      .hoverCursor(.pointingHand)
      .disabled(focusing)
      .help(focusing ? "Focusing on this now" : "Focus on this")
      .accessibilityLabel(focusing ? "Focusing on \(task.title)" : "Focus on \(task.title)")
    }
  }

  private func start() {
    Task { await appState.startFocus(on: task) }
  }
}

private struct TaskDetailPanel: View {
  let task: TaskEntity
  let onEditTask: (TaskEntity) -> Void

  @EnvironmentObject private var appState: AppState

  @State private var subtaskDraft = ""
  @State private var descriptionExpanded = false

  var body: some View {
    VStack(alignment: .leading, spacing: 10) {
      Label("Created \(task.createdAt.formatted(date: .numeric, time: .omitted))", systemImage: "clock")
        .font(SerenityType.caption)
        .foregroundStyle(SerenityPalette.textSecondary)

      if Snooze.isSnoozed(task.tags), let key = Snooze.returnDayKey(of: task.tags), let day = Snooze.day(fromKey: key) {
        Label("Snoozed until \(AppState.snoozeDayText(day))", systemImage: "moon.zzz")
          .font(SerenityType.caption)
          .foregroundStyle(SerenityPalette.textSecondary)
      }

      let focused = appState.focusMinutes(onTask: task.id)
      if focused > 0 {
        Label("\(TodayBriefing.durationText(minutes: focused)) of focus", systemImage: "timer")
          .font(SerenityType.caption)
          .foregroundStyle(SerenityPalette.textSecondary)
      }

      if let description = task.description, !description.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
        descriptionPreview(description)
      }

      let tags = TaskLength.shownTags(task.tags).filter { !Snooze.isTag($0) }
      if !tags.isEmpty {
        taskEditorButton(accessibilityLabel: "Edit task \(task.title) tags") {
          HStack(spacing: 6) {
            ForEach(tags.prefix(4), id: \.self) { tag in
              serenityChip(tag)
            }
            if tags.count > 4 {
              serenityChip("+\(tags.count - 4)")
            }
          }
        }
      }

      if !task.subtasks.isEmpty {
        VStack(alignment: .leading, spacing: 4) {
          ForEach(task.subtasks, id: \.id) { subtask in
            Button {
              Task { await appState.toggleSubtask(taskID: task.id, subtaskID: subtask.id) }
            } label: {
              HStack(spacing: 6) {
                SerenityCheckbox(isOn: subtask.completed, size: 15)
                Text(subtask.title)
                  .font(SerenityType.caption)
                  .strikethrough(subtask.completed)
                Spacer()
              }
            }
            .buttonStyle(.plain)
            .hoverCursor(.pointingHand)
          }
        }
      }

      HStack(spacing: 8) {
        TextField("Add subtask", text: $subtaskDraft)
          .textFieldStyle(.plain)
          .serenityInputField()

        Button("Add") {
          let subtaskText = subtaskDraft
          Task { await appState.addSubtask(taskID: task.id, title: subtaskText) }
          subtaskDraft = ""
        }
        .buttonStyle(SerenitySecondaryButtonStyle())
        .hoverCursor(.pointingHand)
      }

      TaskActivityLogView(
        task: task,
        onAddComment: { text in
          Task { await appState.addTaskComment(taskID: task.id, text: text) }
        },
        onUpdateComment: { commentID, text in
          Task { await appState.updateTaskComment(taskID: task.id, commentID: commentID, text: text) }
        },
        onDeleteComment: { commentID in
          Task { await appState.deleteTaskComment(taskID: task.id, commentID: commentID) }
        }
      )

      HStack(spacing: 8) {
        FocusOnTaskButton(task: task, showsTitle: true)

        Spacer()

        Button("Edit") {
          onEditTask(task)
        }
        .buttonStyle(SerenitySecondaryButtonStyle())
        .hoverCursor(.pointingHand)

        Button("Delete", role: .destructive) {
          Task { await appState.deleteTask(id: task.id) }
        }
        .buttonStyle(SerenitySecondaryButtonStyle())
        .hoverCursor(.pointingHand)
      }
    }
    .transition(.opacity.combined(with: .move(edge: .top)))
  }

  private func taskEditorButton<Content: View>(
    accessibilityLabel: String,
    @ViewBuilder content: () -> Content
  ) -> some View {
    Button {
      onEditTask(task)
    } label: {
      content()
        .frame(maxWidth: .infinity, alignment: .leading)
        .contentShape(Rectangle())
    }
    .buttonStyle(.plain)
    .hoverCursor(.pointingHand)
    .accessibilityLabel(accessibilityLabel)
    .accessibilityAddTraits(.isButton)
  }

  private func descriptionPreview(_ description: String) -> some View {
    let shouldCollapse = TaskMarkdownParser.shouldCollapseInTaskList(description)
    let isExpanded = descriptionExpanded

    return VStack(alignment: .leading, spacing: 6) {
      taskEditorButton(accessibilityLabel: "Edit task \(task.title) description") {
        GitHubFlavoredMarkdownView(markdown: description, compact: !isExpanded)
          .frame(maxWidth: .infinity, alignment: .leading)
          .frame(maxHeight: shouldCollapse && !isExpanded ? 132 : nil, alignment: .top)
          .clipped()
          .mask(alignment: .bottom) {
            if shouldCollapse && !isExpanded {
              VStack(spacing: 0) {
                Rectangle()
                LinearGradient(
                  colors: [.black, .black.opacity(0)],
                  startPoint: .top,
                  endPoint: .bottom
                )
                .frame(height: 28)
              }
            } else {
              Rectangle()
            }
          }
      }

      if shouldCollapse {
        Button {
          withAnimation(.easeInOut(duration: 0.18)) {
            descriptionExpanded.toggle()
          }
        } label: {
          Label(isExpanded ? "Show less" : "Read more", systemImage: isExpanded ? "chevron.up" : "chevron.down")
            .font(SerenityType.caption.weight(.semibold))
        }
        .buttonStyle(.plain)
        .foregroundStyle(SerenityPalette.accent)
        .hoverCursor(.pointingHand)
      }
    }
  }
}

/// A task's history on one rail: the comments you wrote and the events the task
/// recorded. Comments carry body weight and a solid dot, events stay at caption
/// with a hollow one — skim the solid dots and you have read the comments.
private struct TaskActivityLogView: View {
  enum Filter: String, CaseIterable, Identifiable {
    case all
    case comments

    var id: String { rawValue }

    var title: String {
      switch self {
      case .all:
        return "All"
      case .comments:
        return "Comments"
      }
    }
  }

  private struct Entry: Identifiable {
    let id: String
    let isComment: Bool
    let text: String
    let date: Date
    let edited: Bool
  }

  let task: TaskEntity
  let onAddComment: (String) -> Void
  let onUpdateComment: (String, String) -> Void
  let onDeleteComment: (String) -> Void

  @State private var filter: Filter = .all
  @State private var draft = ""
  @State private var isComposing = false
  @State private var editingID: String?
  @State private var editDraft = ""
  @State private var confirmingID: String?
  @State private var showsEveryEntry = false
  @State private var hoveredID: String?
  @FocusState private var composerFocused: Bool

  /// Past this many entries the log folds to its first and last few. A task you
  /// have been chewing on for weeks should not push the list off the screen.
  private static let foldThreshold = 8
  private static let foldTail = 5
  private static let gutter: CGFloat = 22

  var body: some View {
    VStack(alignment: .leading, spacing: 10) {
      Divider()
        .overlay(SerenityPalette.thinBorder)

      header

      VStack(alignment: .leading, spacing: 0) {
        ForEach(Array(visibleEntries.enumerated()), id: \.element.id) { index, entry in
          entryRow(entry)

          if index == 0, foldedCount > 0 {
            foldRow
          }
        }

        if filteredEntries.isEmpty {
          railed(dot: EmptyView()) {
            Text("No comments on this task yet.")
              .font(SerenityType.caption)
              .foregroundStyle(SerenityPalette.textSecondary)
          }
        }

        composerRow
      }
      .overlay(alignment: .topLeading) {
        Rectangle()
          .fill(SerenityPalette.thinBorder)
          .frame(width: 1)
      }
      .padding(.leading, 4)
    }
  }

  // MARK: entries

  private var allEntries: [Entry] {
    let created = Entry(
      id: "created-\(task.id)",
      isComment: false,
      text: "Task created",
      date: task.createdAt,
      edited: false
    )

    let logged = task.activity.map {
      Entry(
        id: $0.id,
        isComment: $0.kind == .comment,
        text: $0.text,
        date: $0.createdAt,
        edited: $0.editedAt != nil
      )
    }

    return ([created] + logged).sorted { $0.date < $1.date }
  }

  private var filteredEntries: [Entry] {
    filter == .comments ? allEntries.filter(\.isComment) : allEntries
  }

  private var commentCount: Int {
    task.activity.filter { $0.kind == .comment }.count
  }

  private var foldedCount: Int {
    guard !showsEveryEntry, filteredEntries.count > Self.foldThreshold else { return 0 }
    return filteredEntries.count - Self.foldTail - 1
  }

  private var visibleEntries: [Entry] {
    guard foldedCount > 0 else { return filteredEntries }
    return [filteredEntries[0]] + filteredEntries.suffix(Self.foldTail)
  }

  // MARK: chrome

  private var header: some View {
    HStack(spacing: 6) {
      Image(systemName: "clock")
      Text(headingText)
      Spacer(minLength: 8)
      filterControl
    }
    .font(SerenityType.caption.weight(.semibold))
    .foregroundStyle(SerenityPalette.textSecondary)
  }

  private var headingText: String {
    filter == .comments
      ? "Activity · \(commentCount) of \(allEntries.count)"
      : "Activity · \(allEntries.count)"
  }

  private var filterControl: some View {
    HStack(spacing: 2) {
      ForEach(Filter.allCases) { option in
        Button {
          withAnimation(.easeInOut(duration: 0.18)) {
            filter = option
          }
        } label: {
          Text(option.title)
            .font(SerenityType.caption)
            .foregroundStyle(filter == option ? SerenityPalette.textOnInteractiveSurface : SerenityPalette.textSecondary)
            .padding(.horizontal, 10)
            .padding(.vertical, 3)
            .background(
              RoundedRectangle(cornerRadius: 6, style: .continuous)
                .fill(filter == option ? SerenityPalette.activeItemBackground : Color.clear)
            )
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .hoverCursor(.pointingHand)
        .accessibilityLabel(option == .all ? "Show all activity" : "Show comments only")
      }
    }
    .padding(2)
    .background(SerenityPalette.panelBackgroundRaised, in: RoundedRectangle(cornerRadius: 8, style: .continuous))
    .overlay(
      RoundedRectangle(cornerRadius: 8, style: .continuous)
        .stroke(SerenityPalette.thinBorder, lineWidth: 1)
    )
  }

  // MARK: rows

  /// Every row hangs off the same rail: a fixed gutter holding the dot, then
  /// the content. The rail itself is one overlay on the stack.
  private func railed<Dot: View, Content: View>(
    dot: Dot,
    @ViewBuilder content: () -> Content
  ) -> some View {
    HStack(alignment: .top, spacing: 0) {
      ZStack(alignment: .topLeading) {
        Color.clear.frame(width: Self.gutter, height: 1)
        dot
      }
      content()
      Spacer(minLength: 0)
    }
    .padding(.vertical, 7)
  }

  private var solidDot: some View {
    Circle()
      .fill(SerenityPalette.textSecondary)
      .frame(width: 7, height: 7)
      .offset(x: -3, y: 5)
  }

  private var hollowDot: some View {
    Circle()
      .fill(SerenityPalette.panelBackground)
      .overlay(Circle().stroke(SerenityPalette.border, lineWidth: 1))
      .frame(width: 5, height: 5)
      .offset(x: -2, y: 6)
  }

  @ViewBuilder
  private func entryRow(_ entry: Entry) -> some View {
    railed(dot: entry.isComment ? AnyView(solidDot) : AnyView(hollowDot)) {
      if entry.id == editingID {
        editor(for: entry)
      } else if entry.id == confirmingID {
        deleteConfirmation(for: entry)
      } else if entry.isComment {
        comment(entry)
      } else {
        event(entry)
      }
    }
    .contentShape(Rectangle())
    .onHover { hovering in
      if hovering {
        hoveredID = entry.id
      } else if hoveredID == entry.id {
        hoveredID = nil
      }
    }
  }

  private func comment(_ entry: Entry) -> some View {
    VStack(alignment: .leading, spacing: 2) {
      HStack(spacing: 8) {
        Text(stamp(for: entry))
          .font(SerenityType.caption)
          .foregroundStyle(SerenityPalette.textSecondary)

        Spacer(minLength: 0)

        if showsActions(for: entry) {
          commentActions(entry)
        }
      }
      .frame(minHeight: 16)

      Text(entry.text)
        .font(SerenityType.body)
        .foregroundStyle(SerenityPalette.textPrimary)
        .fixedSize(horizontal: false, vertical: true)
        .frame(maxWidth: .infinity, alignment: .leading)
    }
  }

  private func commentActions(_ entry: Entry) -> some View {
    HStack(spacing: 2) {
      Button {
        editDraft = entry.text
        editingID = entry.id
        confirmingID = nil
      } label: {
        Image(systemName: "pencil")
          .font(SerenityType.scaledSystem(size: 11, weight: .regular))
          .frame(width: 20, height: 20)
          .contentShape(Rectangle())
      }
      .buttonStyle(.plain)
      .foregroundStyle(SerenityPalette.textSecondary)
      .hoverCursor(.pointingHand)
      .accessibilityLabel("Edit comment")

      Button {
        confirmingID = entry.id
        editingID = nil
      } label: {
        Image(systemName: "trash")
          .font(SerenityType.scaledSystem(size: 11, weight: .regular))
          .frame(width: 20, height: 20)
          .contentShape(Rectangle())
      }
      .buttonStyle(.plain)
      .foregroundStyle(SerenityPalette.textSecondary)
      .hoverCursor(.pointingHand)
      .accessibilityLabel("Delete comment")
    }
  }

  private func event(_ entry: Entry) -> some View {
    HStack(spacing: 8) {
      Text(stamp(for: entry))
        .font(SerenityType.caption)
        .foregroundStyle(SerenityPalette.textSecondary.opacity(0.7))
      Text(entry.text)
        .font(SerenityType.caption)
        .foregroundStyle(SerenityPalette.textSecondary)
        .fixedSize(horizontal: false, vertical: true)
    }
  }

  private func editor(for entry: Entry) -> some View {
    VStack(alignment: .leading, spacing: 8) {
      TextField("Comment", text: $editDraft, axis: .vertical)
        .textFieldStyle(.plain)
        .lineLimit(2...10)
        .serenityInputField()

      HStack(spacing: 8) {
        Text(stamp(for: entry))
          .font(SerenityType.caption)
          .foregroundStyle(SerenityPalette.textSecondary)

        Spacer(minLength: 0)

        Button("Cancel") {
          editingID = nil
          editDraft = ""
        }
        .buttonStyle(SerenitySecondaryButtonStyle())
        .hoverCursor(.pointingHand)

        Button("Save") {
          onUpdateComment(entry.id, editDraft)
          editingID = nil
          editDraft = ""
        }
        .buttonStyle(SerenityPrimaryButtonStyle())
        .hoverCursor(.pointingHand)
        .disabled(editDraft.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
      }
    }
  }

  /// Inline rather than a confirmationDialog: a sheet for one line of your own
  /// text is heavy. Deleting a project keeps its dialog — that one orphans tasks.
  private func deleteConfirmation(for entry: Entry) -> some View {
    HStack(spacing: 8) {
      Text("Delete this comment?")
        .font(SerenityType.bodyMedium)
        .foregroundStyle(SerenityPalette.textPrimary)

      Spacer(minLength: 0)

      Button("Cancel") {
        confirmingID = nil
      }
      .buttonStyle(SerenitySecondaryButtonStyle())
      .hoverCursor(.pointingHand)

      Button("Delete", role: .destructive) {
        onDeleteComment(entry.id)
        confirmingID = nil
      }
      .buttonStyle(SerenitySecondaryButtonStyle())
      .foregroundStyle(Color.red.opacity(0.9))
      .hoverCursor(.pointingHand)
    }
  }

  private var foldRow: some View {
    railed(
      dot: Circle()
        .fill(SerenityPalette.accent.opacity(0.5))
        .frame(width: 5, height: 5)
        .offset(x: -2, y: 6)
    ) {
      Button {
        withAnimation(.easeInOut(duration: 0.18)) {
          showsEveryEntry = true
        }
      } label: {
        Label("Show \(foldedCount) earlier entries", systemImage: "chevron.down")
          .font(SerenityType.caption.weight(.semibold))
      }
      .buttonStyle(.plain)
      .foregroundStyle(SerenityPalette.accent)
      .hoverCursor(.pointingHand)
    }
  }

  private var composerRow: some View {
    railed(
      dot: Circle()
        .fill(SerenityPalette.panelBackground)
        .overlay(Circle().stroke(SerenityPalette.border, lineWidth: 1))
        .overlay(
          Image(systemName: "plus")
            .font(SerenityType.scaledSystem(size: 6, weight: .bold))
            .foregroundStyle(SerenityPalette.textSecondary)
        )
        .frame(width: 11, height: 11)
        .offset(x: -5, y: 12)
    ) {
      VStack(alignment: .leading, spacing: 8) {
        TextField("Write a comment…", text: $draft, axis: .vertical)
          .textFieldStyle(.plain)
          .lineLimit(isComposing ? 3...8 : 1...4)
          .serenityInputField()
          .focused($composerFocused)

        if isComposing {
          HStack(spacing: 8) {
            Text("⌘↩ to post")
              .font(SerenityType.caption)
              .foregroundStyle(SerenityPalette.textSecondary)

            Spacer(minLength: 0)

            Button("Cancel") {
              draft = ""
              composerFocused = false
              withAnimation(.easeOut(duration: 0.16)) {
                isComposing = false
              }
            }
            .buttonStyle(SerenitySecondaryButtonStyle())
            .hoverCursor(.pointingHand)

            Button("Post", action: post)
              .buttonStyle(SerenityPrimaryButtonStyle())
              .hoverCursor(.pointingHand)
              .keyboardShortcut(.return, modifiers: .command)
              .disabled(draft.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
          }
        }
      }
      .onChange(of: composerFocused) { _, focused in
        guard focused else { return }
        withAnimation(.easeOut(duration: 0.16)) {
          isComposing = true
        }
      }
    }
  }

  // MARK: actions

  private func post() {
    let text = draft
    guard !text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else { return }

    onAddComment(text)
    draft = ""
    composerFocused = false
    withAnimation(.easeOut(duration: 0.16)) {
      isComposing = false
    }
  }

  private func stamp(for entry: Entry) -> String {
    let elapsed = SerenityDateText.elapsed(entry.date)
    return entry.edited ? "\(elapsed) · edited" : elapsed
  }

  /// Hover reveals the per-comment controls on the Mac; touch has no hover, so
  /// they stay put there.
  private func showsActions(for entry: Entry) -> Bool {
#if os(macOS)
    return hoveredID == entry.id
#else
    return true
#endif
  }
}

struct TaskEditorView: View {
  @Binding var draft: TaskEditorDraft
  let availableProjects: [ProjectEntity]
  let onCancel: () -> Void
  let onSave: () async -> Bool

  @State private var isSaving = false

  var body: some View {
    VStack(spacing: 0) {
      HStack(spacing: 12) {
        Text("Edit Task")
          .font(SerenityType.bodyLarge.weight(.semibold))
        Spacer()
        Button(action: onCancel) {
          Image(systemName: "xmark")
            .font(SerenityType.scaledSystem(size: 12, weight: .semibold))
            .frame(width: 28, height: 28)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .foregroundStyle(SerenityPalette.textSecondary)
        .hoverCursor(.pointingHand)
        .accessibilityLabel("Close task editor")
      }
      .padding(16)

      Divider()
        .overlay(SerenityPalette.thinBorder)

      ScrollView {
        VStack(alignment: .leading, spacing: 16) {
          editorSection("Title") {
            TextField("Title", text: $draft.title)
              .textFieldStyle(.plain)
              .serenityInputField()
          }

          editorSection("Description") {
            TaskMarkdownDescriptionField(text: $draft.description, minHeight: 150)
          }

          editorSection("Schedule") {
            VStack(alignment: .leading, spacing: 10) {
              HStack(spacing: 10) {
                SerenityDropdownField(
                  placeholder: "Priority",
                  selection: $draft.priority,
                  options: priorityDropdownOptions
                )
                .frame(maxWidth: .infinity)

                Toggle("Due date", isOn: $draft.hasDueDate)
                  .serenitySwitch()
              }

              if draft.hasDueDate {
                DueDateSelectionField(selection: $draft.dueDate)
                  .frame(maxWidth: .infinity, alignment: .leading)
              }
            }
          }

          editorSection("Repeat") {
            VStack(alignment: .leading, spacing: 10) {
              SerenityDropdownField(
                placeholder: "Never",
                selection: $draft.repeatRule,
                options: repeatRuleOptions
              )
              .frame(maxWidth: .infinity)

              if draft.repeatRule == .customDays {
                Stepper(
                  "Every \(draft.repeatInterval) day\(draft.repeatInterval == 1 ? "" : "s")",
                  value: $draft.repeatInterval,
                  in: 1...365
                )
                .font(SerenityType.body)
              }

              if draft.repeatRule != .never {
                Text("Completing this task creates the next one automatically.")
                  .font(SerenityType.caption)
                  .foregroundStyle(SerenityPalette.textSecondary)
              }
            }
          }

          editorSection("Project") {
            SerenityDropdownField(
              placeholder: "No project",
              selection: $draft.selectedProjectID,
              options: projectDropdownOptions
            )
            .frame(maxWidth: .infinity)
          }

          editorSection("Tags") {
            SerenityTagInputField(tags: $draft.tags, inputText: $draft.tagInputText)
          }

          editorSection("Subtasks") {
            VStack(alignment: .leading, spacing: 8) {
              ForEach($draft.subtasks) { $subtask in
                HStack(spacing: 8) {
                  Button {
                    subtask.completed.toggle()
                  } label: {
                    SerenityCheckbox(isOn: subtask.completed, size: 16)
                  }
                  .buttonStyle(.plain)
                  .hoverCursor(.pointingHand)
                  .accessibilityLabel(subtask.completed ? "Mark subtask incomplete" : "Mark subtask complete")

                  TextField("Subtask", text: $subtask.title)
                    .textFieldStyle(.plain)

                  Button(role: .destructive) {
                    draft.subtasks.removeAll { $0.id == subtask.id }
                  } label: {
                    Image(systemName: "trash")
                      .foregroundStyle(Color.red.opacity(0.8))
                  }
                  .buttonStyle(.plain)
                  .hoverCursor(.pointingHand)
                  .accessibilityLabel("Delete subtask")
                }
                .padding(.horizontal, 10)
                .padding(.vertical, 8)
                .background(SerenityPalette.panelBackgroundRaised, in: RoundedRectangle(cornerRadius: 10, style: .continuous))
                .overlay(
                  RoundedRectangle(cornerRadius: 10, style: .continuous)
                    .stroke(SerenityPalette.thinBorder, lineWidth: 1)
                )
              }

              HStack(spacing: 8) {
                TextField("Add subtask", text: $draft.subtaskInputText)
                  .textFieldStyle(.plain)
                  .serenityInputField()
                  .onSubmit(addPendingSubtask)

                Button("Add", action: addPendingSubtask)
                  .buttonStyle(SerenitySecondaryButtonStyle())
                  .disabled(draft.subtaskInputText.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
                  .hoverCursor(.pointingHand)
              }
            }
          }
        }
        .padding(16)
      }

      Divider()
        .overlay(SerenityPalette.thinBorder)

      HStack(spacing: 8) {
        Spacer()
        Button("Cancel", action: onCancel)
          .buttonStyle(SerenitySecondaryButtonStyle())
          .hoverCursor(.pointingHand)

        Button {
          Task {
            isSaving = true
            _ = await onSave()
            isSaving = false
          }
        } label: {
          if isSaving {
            ProgressView()
              .controlSize(.small)
          } else {
            Text("Save")
          }
        }
        .buttonStyle(SerenityPrimaryButtonStyle())
        .disabled(isSaving || draft.title.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
        .hoverCursor(.pointingHand)
      }
      .padding(16)
      .background(SerenityPalette.panelBackground)
    }
    .background(SerenityPalette.panelBackground)
  }

  private func editorSection<Content: View>(
    _ title: String,
    @ViewBuilder content: () -> Content
  ) -> some View {
    VStack(alignment: .leading, spacing: 7) {
      Text(title)
        .font(SerenityType.caption.weight(.semibold))
        .foregroundStyle(SerenityPalette.textSecondary)
      content()
    }
  }

  private func addPendingSubtask() {
    let title = draft.subtaskInputText.trimmingCharacters(in: .whitespacesAndNewlines)
    guard !title.isEmpty else { return }
    draft.subtasks.append(
      TaskSubtask(id: UUID().uuidString, title: title, completed: false, order: draft.subtasks.count)
    )
    draft.subtaskInputText = ""
  }

  private var projectDropdownOptions: [SerenityDropdownOption<String>] {
    [SerenityDropdownOption(value: "", title: "No project", systemImage: "minus.circle")] +
      availableProjects.map { project in
        SerenityDropdownOption(
          value: project.id,
          title: project.name,
          subtitle: project.description,
          tint: ProjectColorCodec.color(from: project.color) ?? SerenityPalette.accent
        )
      }
  }

  private var priorityDropdownOptions: [SerenityDropdownOption<TaskPriority>] {
    TaskPriority.allCases.map { value in
      SerenityDropdownOption(
        value: value,
        title: value.rawValue.capitalized,
        systemImage: priorityIcon(value),
        tint: priorityColor(value)
      )
    }
  }

  private var repeatRuleOptions: [SerenityDropdownOption<TaskEditorDraft.RepeatRule>] {
    TaskEditorDraft.RepeatRule.allCases.map { rule in
      SerenityDropdownOption(
        value: rule,
        title: rule.title,
        systemImage: rule == .never ? "minus.circle" : "repeat"
      )
    }
  }

  private func priorityIcon(_ value: TaskPriority) -> String {
    switch value {
    case .low:
      return "arrow.down.circle"
    case .medium:
      return "equal.circle"
    case .high:
      return "exclamationmark.circle"
    }
  }

  private func priorityColor(_ value: TaskPriority) -> Color {
    switch value {
    case .low:
      return .mint
    case .medium:
      return .orange
    case .high:
      return .red
    }
  }
}

private struct JournalEntryEditorView: View {
  let entry: JournalEntryEntity
  let onSave: (String, String, JournalMood?, [String]) -> Void

  @Environment(\.dismiss) private var dismiss

  @State private var title: String
  @State private var content: String
  @State private var mood: JournalMood?
  @State private var tags: [String]
  @State private var tagInputText = ""

  init(entry: JournalEntryEntity, onSave: @escaping (String, String, JournalMood?, [String]) -> Void) {
    self.entry = entry
    self.onSave = onSave
    _title = State(initialValue: entry.title ?? "")
    _content = State(initialValue: entry.content)
    _mood = State(initialValue: entry.mood)
    _tags = State(initialValue: entry.tags)
  }

  var body: some View {
    VStack(alignment: .leading, spacing: 12) {
      Text("Edit Journal Entry")
        .font(SerenityType.bodyLarge.weight(.semibold))

      TextField("Title", text: $title)
        .textFieldStyle(.plain)
        .serenityInputField()
      TextEditor(text: $content)
        .serenityTextArea(minHeight: 150)

      Picker("Mood", selection: $mood) {
        Text("None").tag(Optional<JournalMood>.none)
        ForEach([JournalMood.happy, .neutral, .sad, .excited, .stressed], id: \.rawValue) { moodValue in
          Text(moodValue.rawValue.capitalized)
            .tag(Optional(moodValue))
        }
      }
      .frame(maxWidth: 240)

      SerenityTagInputField(tags: $tags, inputText: $tagInputText)

      HStack {
        Spacer()
        Button("Cancel") {
          dismiss()
        }
        .hoverCursor(.pointingHand)
        Button("Save") {
          onSave(title, content, mood, tagsIncludingPendingInput(tags, input: tagInputText))
          dismiss()
        }
        .buttonStyle(SerenityPrimaryButtonStyle())
          .hoverCursor(.pointingHand)
      }
    }
    .padding(20)
  }
}

private struct ProjectEditorView: View {
  let project: ProjectEntity
  let onSave: (String, String, String) -> Void

  @Environment(\.dismiss) private var dismiss

  @State private var name: String
  @State private var description: String
  @State private var color: Color

  init(project: ProjectEntity, onSave: @escaping (String, String, String) -> Void) {
    self.project = project
    self.onSave = onSave
    _name = State(initialValue: project.name)
    _description = State(initialValue: project.description ?? "")
    _color = State(initialValue: ProjectColorCodec.color(from: project.color) ?? ProjectColorCodec.fallbackColor)
  }

  var body: some View {
    VStack(alignment: .leading, spacing: 12) {
      Text("Edit Project")
        .font(SerenityType.bodyLarge.weight(.semibold))

      TextField("Name", text: $name)
        .textFieldStyle(.plain)
        .serenityInputField()
      TextField("Description", text: $description)
        .textFieldStyle(.plain)
        .serenityInputField()
      HStack(spacing: 10) {
        ColorPicker("Project color", selection: $color, supportsOpacity: false)
        Text(ProjectColorCodec.hex(from: color))
          .font(SerenityType.scaledSystem(size: 11, weight: .regular, design: .monospaced))
          .foregroundStyle(.secondary)
      }

      HStack {
        Spacer()
        Button("Cancel") {
          dismiss()
        }
        .hoverCursor(.pointingHand)
        Button("Save") {
          onSave(name, description, ProjectColorCodec.hex(from: color))
          dismiss()
        }
        .buttonStyle(SerenityPrimaryButtonStyle())
          .hoverCursor(.pointingHand)
      }
    }
    .padding(20)
  }
}

private extension Calendar {
  func startOfMonth(for date: Date) -> Date {
    let components = dateComponents([.year, .month], from: date)
    return self.date(from: components) ?? date
  }

  func orderedVeryShortStandaloneWeekdaySymbols() -> [String] {
    let symbols = veryShortStandaloneWeekdaySymbols
    let offset = max(min(firstWeekday - 1, symbols.count - 1), 0)
    return Array(symbols[offset...]) + Array(symbols[..<offset])
  }

  func monthGridDates(for month: Date) -> [Date] {
    let monthStart = startOfMonth(for: month)
    guard let dayRange = range(of: .day, in: .month, for: monthStart),
          let monthEnd = date(byAdding: .day, value: dayRange.count - 1, to: monthStart) else {
      return [startOfDay(for: monthStart)]
    }

    let leadingDays = (component(.weekday, from: monthStart) - firstWeekday + 7) % 7
    let trailingDays = (firstWeekday + 6 - component(.weekday, from: monthEnd) + 7) % 7

    guard let gridStart = date(byAdding: .day, value: -leadingDays, to: monthStart),
          let gridEnd = date(byAdding: .day, value: trailingDays, to: monthEnd) else {
      return [startOfDay(for: monthStart)]
    }

    var dates: [Date] = []
    var cursor = startOfDay(for: gridStart)
    let end = startOfDay(for: gridEnd)
    while cursor <= end {
      dates.append(cursor)
      guard let next = date(byAdding: .day, value: 1, to: cursor) else { break }
      cursor = next
    }
    return dates
  }
}

private enum ProjectColorCodec {
  static let fallbackHex = "#4A90E2"
  static let fallbackColor = Color(red: 0.29, green: 0.56, blue: 0.89)

  static func color(from hex: String) -> Color? {
    let sanitized = hex
      .trimmingCharacters(in: .whitespacesAndNewlines)
      .replacingOccurrences(of: "#", with: "")
      .uppercased()

    guard sanitized.count == 6 else { return nil }

    var value: UInt64 = 0
    guard Scanner(string: sanitized).scanHexInt64(&value) else { return nil }

    let red = Double((value & 0xFF0000) >> 16) / 255.0
    let green = Double((value & 0x00FF00) >> 8) / 255.0
    let blue = Double(value & 0x0000FF) / 255.0

    return Color(red: red, green: green, blue: blue)
  }

  static func hex(from color: Color) -> String {
#if os(macOS)
    guard let converted = NSColor(color).usingColorSpace(.sRGB) else {
      return fallbackHex
    }

    let red = Int(round(converted.redComponent * 255))
    let green = Int(round(converted.greenComponent * 255))
    let blue = Int(round(converted.blueComponent * 255))
#else
    let converted = UIColor(color)
    var redComponent: CGFloat = 0
    var greenComponent: CGFloat = 0
    var blueComponent: CGFloat = 0
    var alphaComponent: CGFloat = 0

    guard converted.getRed(&redComponent, green: &greenComponent, blue: &blueComponent, alpha: &alphaComponent) else {
      return fallbackHex
    }

    let red = Int(round(redComponent * 255))
    let green = Int(round(greenComponent * 255))
    let blue = Int(round(blueComponent * 255))
#endif

    return String(format: "#%02X%02X%02X", red, green, blue)
  }
}

/// Stays up while the chosen remote backend is unreachable. Nothing falls back on its own: the
/// local database is a different dataset, so moving to it is the user's decision.
private struct BackendUnavailableBanner: View {
  @EnvironmentObject private var appState: AppState
  @State private var retrying = false

  var body: some View {
    let profile = appState.backendSelectionState.activeProfile
    HStack(alignment: .center, spacing: 12) {
      Image(systemName: "exclamationmark.icloud.fill")
        .foregroundStyle(.orange)
      VStack(alignment: .leading, spacing: 2) {
        Text("\(profile.title) is unreachable")
          .font(SerenityType.bodyMedium.weight(.semibold))
        Text("What's on screen may be out of date, and changes won't save until it's back.")
          .font(SerenityType.caption)
          .foregroundStyle(SerenityPalette.textSecondary)
      }
      Spacer(minLength: 8)
      Button(retrying ? "Retrying…" : "Retry") {
        retrying = true
        Task {
          await appState.retryActiveBackend()
          retrying = false
        }
      }
      .buttonStyle(SerenitySecondaryButtonStyle())
      .disabled(retrying)
      Button("Switch to local") {
        Task { await appState.switchToLocalBackend() }
      }
      .buttonStyle(SerenitySecondaryButtonStyle())
    }
    .padding(.horizontal, 16)
    .padding(.vertical, 10)
    .background(.ultraThinMaterial)
    .overlay(alignment: .bottom) {
      Rectangle()
        .fill(SerenityPalette.border)
        .frame(height: 1)
    }
    .help(appState.validationState(for: profile).message)
  }
}

private struct ToastBanner: View {
  let message: String

  var body: some View {
    HStack(spacing: 8) {
      Image(systemName: "checkmark.circle.fill")
        .foregroundStyle(SerenityPalette.accent)
      Text(message)
        .font(SerenityType.bodyMedium.weight(.medium))
    }
    .padding(.horizontal, 14)
    .padding(.vertical, 10)
    .background(.ultraThinMaterial, in: Capsule())
    .overlay(
      Capsule()
        .stroke(SerenityPalette.border, lineWidth: 1)
    )
    .shadow(color: .black.opacity(0.18), radius: 8, x: 0, y: 4)
    .transition(.move(edge: .top).combined(with: .opacity))
  }
}

// MARK: - Routines

private struct RoutineEditorTarget: Identifiable {
  let routine: RoutineEntity?
  var id: String { routine?.id ?? "new" }
}

private struct RoutinesSectionView: View {
  @EnvironmentObject private var appState: AppState
  @State private var editorTarget: RoutineEditorTarget?
  @State private var showArchived = false
  @State private var highlightedRoutineID: String?
  @Binding var gymRoutineID: String?

  var body: some View {
    let summaries = appState.routineSummaries()
    let scheduledToday = summaries.filter(\.isScheduledToday)
    let notToday = summaries.filter { !$0.isScheduledToday }

    VStack(alignment: .leading, spacing: 18) {
      if appState.settings.backendProfile != .sqliteLocal {
        Text(AppState.routinesNeedLocalStorageMessage)
          .font(SerenityType.body)
          .foregroundStyle(SerenityPalette.textSecondary)
          .padding(14)
          .frame(maxWidth: .infinity, alignment: .leading)
          .background(SerenityPalette.panelBackground, in: RoundedRectangle(cornerRadius: 14, style: .continuous))
          .overlay(RoundedRectangle(cornerRadius: 14, style: .continuous).stroke(SerenityPalette.border, lineWidth: 1))
      }

      HStack(alignment: .center, spacing: 12) {
        Text("Tick today only. A missed day resets the streak; a skip keeps it.")
          .font(SerenityType.body)
          .foregroundStyle(SerenityPalette.textSecondary)
        Spacer(minLength: 8)
        Button {
          editorTarget = RoutineEditorTarget(routine: nil)
        } label: {
          Label("New routine", systemImage: "plus")
        }
        .buttonStyle(SerenityPrimaryButtonStyle())
        .hoverCursor(.pointingHand)
      }

      if summaries.isEmpty {
        emptyState
      } else {
        ForEach(RoutineTimeOfDay.allCases, id: \.self) { timeOfDay in
          let group = scheduledToday.filter { $0.routine.timeOfDay == timeOfDay }
          if !group.isEmpty {
            routineGroup(title: timeOfDay.title, summaries: group)
          }
        }
        if !notToday.isEmpty {
          routineGroup(title: "Not today", summaries: notToday)
        }
      }

      if !appState.archivedRoutines.isEmpty {
        archivedSection
      }
    }
    .onAppear {
      if let id = appState.focusedRoutineID {
        highlightedRoutineID = id
        appState.focusedRoutineID = nil
      }
    }
    .sheet(item: $editorTarget) { target in
      RoutineEditorSheet(routine: target.routine) { title, schedule, timeOfDay in
        Task {
          if var routine = target.routine {
            routine.title = title
            routine.schedule = schedule
            routine.timeOfDay = timeOfDay
            await appState.updateRoutine(routine)
          } else {
            await appState.createRoutine(title: title, schedule: schedule, timeOfDay: timeOfDay)
          }
        }
      }
      .withKind { title, schedule, timeOfDay, kind, starter in
        Task {
          let id = await appState.saveRoutine(target.routine, title: title, schedule: schedule, timeOfDay: timeOfDay, kind: kind, starter: starter)
          if target.routine == nil, kind == .workout { gymRoutineID = id }
        }
      }
    }
  }

  private var emptyState: some View {
    VStack(spacing: 8) {
      Image(systemName: "repeat")
        .font(SerenityType.scaledSystem(size: 28, weight: .regular))
        .foregroundStyle(SerenityPalette.textSecondary.opacity(0.65))
      Text("No routines yet")
        .font(SerenityType.bodyLarge.weight(.medium))
      Text("Add the things you want to do every day or a few times a week, like vitamins, morning pages or a walk.")
        .font(SerenityType.body)
        .foregroundStyle(SerenityPalette.textSecondary)
        .multilineTextAlignment(.center)
        .frame(maxWidth: 420)
    }
    .frame(maxWidth: .infinity)
    .padding(.vertical, 32)
    .routinePanel()
  }

  private func routineGroup(title: String, summaries: [RoutineSummary]) -> some View {
    VStack(alignment: .leading, spacing: 0) {
      Text(title.uppercased())
        .font(SerenityType.scaledSystem(size: 11, weight: .semibold))
        .tracking(0.9)
        .foregroundStyle(SerenityPalette.textSecondary)
        .padding(.horizontal, 16)
        .padding(.top, 14)
        .padding(.bottom, 6)

      ForEach(Array(summaries.enumerated()), id: \.element.id) { index, summary in
        if index > 0 {
          Rectangle()
            .fill(SerenityPalette.thinBorder)
            .frame(height: 1)
            .padding(.horizontal, 16)
        }
        RoutineRow(summary: summary) { action in
          handle(action, for: summary.routine)
        }
        .background(
          highlightedRoutineID == summary.routine.id ? SerenityPalette.attention.opacity(0.08) : Color.clear
        )
      }
    }
    .padding(.bottom, 6)
    .routinePanel()
  }

  private var archivedSection: some View {
    VStack(alignment: .leading, spacing: 10) {
      Button {
        showArchived.toggle()
      } label: {
        HStack(spacing: 8) {
          Image(systemName: showArchived ? "chevron.down" : "chevron.right")
            .font(SerenityType.scaledSystem(size: 11, weight: .semibold))
          Text("Archived (\(appState.archivedRoutines.count))")
            .font(SerenityType.bodyMedium)
          Spacer()
        }
        .foregroundStyle(SerenityPalette.textSecondary)
        .contentShape(Rectangle())
      }
      .buttonStyle(.plain)
      .hoverCursor(.pointingHand)

      if showArchived {
        ForEach(appState.archivedRoutines) { routine in
          HStack(spacing: 12) {
            Text(routine.title)
              .font(SerenityType.body)
              .foregroundStyle(SerenityPalette.textSecondary)
            Spacer()
            Button("Restore") {
              Task { await appState.setRoutineArchived(id: routine.id, archived: false) }
            }
            .buttonStyle(SerenitySecondaryButtonStyle())
            .hoverCursor(.pointingHand)
            Button("Delete", role: .destructive) {
              Task { await appState.deleteRoutine(id: routine.id) }
            }
            .buttonStyle(.borderless)
            .hoverCursor(.pointingHand)
          }
        }
      }
    }
  }

  private func handle(_ action: RoutineRow.Action, for routine: RoutineEntity) {
    switch action {
    case .toggleDone:
      Task { await appState.toggleRoutineDone(id: routine.id) }
    case .toggleSkip:
      Task { await appState.toggleRoutineSkip(id: routine.id) }
    case .edit:
      editorTarget = RoutineEditorTarget(routine: routine)
    case .archive:
      Task { await appState.setRoutineArchived(id: routine.id, archived: true) }
    case .delete:
      Task { await appState.deleteRoutine(id: routine.id) }
    case .open:
      gymRoutineID = routine.id
    }
  }
}

private struct RoutineRow: View {
  enum Action {
    case toggleDone
    case toggleSkip
    case edit
    case archive
    case delete
    case open
  }

  let summary: RoutineSummary
  let perform: (Action) -> Void

  private var isDone: Bool { summary.today == .done }
  private var isSkipped: Bool { summary.today == .skipped }

  var body: some View {
    HStack(spacing: 12) {
      Button {
        perform(.toggleDone)
      } label: {
        SerenityCheckbox(isOn: isDone, size: 22, style: .routine)
          .opacity(summary.isScheduledToday ? 1 : 0.35)
      }
      .buttonStyle(.plain)
      .hoverCursor(.pointingHand)
      .disabled(!summary.isScheduledToday)
      .accessibilityLabel(isDone ? "Mark \(summary.routine.title) not done today" : "Mark \(summary.routine.title) done today")

      VStack(alignment: .leading, spacing: 2) {
        if summary.routine.isWorkout {
          Button { perform(.open) } label: {
            HStack(spacing: 4) {
              Text(summary.routine.title)
                .font(SerenityType.bodyLarge.weight(.medium))
                .foregroundStyle(SerenityPalette.textPrimary)
                .lineLimit(2)
              Image(systemName: "chevron.right")
                .font(SerenityType.scaledSystem(size: 10, weight: .semibold))
                .foregroundStyle(SerenityPalette.textSecondary)
            }
          }
          .buttonStyle(.plain)
          .hoverCursor(.pointingHand)
          .accessibilityHint("Opens sessions, history and progress")
        } else {
          Text(summary.routine.title)
            .font(SerenityType.bodyLarge.weight(.medium))
            .foregroundStyle(SerenityPalette.textPrimary)
            .lineLimit(2)
        }
        Text(detailText)
          .font(SerenityType.caption)
          .foregroundStyle(SerenityPalette.textSecondary)
      }

      Spacer(minLength: 8)

      HStack(spacing: 3) {
        ForEach(Array(summary.lastSevenDays.enumerated()), id: \.offset) { _, mark in
          RoundedRectangle(cornerRadius: 2, style: .continuous)
            .fill(fill(for: mark))
            .overlay(
              RoundedRectangle(cornerRadius: 2, style: .continuous)
                .strokeBorder(mark == .open ? SerenityPalette.textSecondary.opacity(0.6) : .clear, lineWidth: 1)
            )
            .frame(width: 8, height: 8)
        }
      }
      .accessibilityElement(children: .ignore)
      .accessibilityLabel("Last 7 days: \(summary.lastSevenDays.filter { $0 == .done }.count) done")

      Text(summary.streakLabel)
        .font(SerenityType.scaledSystem(size: 13, weight: .medium))
        .monospacedDigit()
        .foregroundStyle(summary.streak == 0 && summary.wasReset ? SerenityPalette.attention : SerenityPalette.textPrimary)
        .frame(minWidth: 52, alignment: .trailing)

      Menu {
        if summary.isScheduledToday && summary.unit == .days {
          Button(isSkipped ? "Undo skip" : "Skip today") { perform(.toggleSkip) }
        }
        if summary.routine.isWorkout {
          Button("Sessions and history") { perform(.open) }
        }
        Button("Edit") { perform(.edit) }
        Button("Archive") { perform(.archive) }
        Divider()
        Button("Delete", role: .destructive) { perform(.delete) }
      } label: {
        Image(systemName: "ellipsis")
          .font(SerenityType.scaledSystem(size: 13, weight: .semibold))
          .foregroundStyle(SerenityPalette.textSecondary)
          .frame(width: 28, height: 28)
          .contentShape(Rectangle())
      }
      .menuStyle(.borderlessButton)
      .menuIndicator(.hidden)
      .fixedSize()
      .accessibilityLabel("More for \(summary.routine.title)")
    }
    .padding(.horizontal, 16)
    .padding(.vertical, 10)
  }

  private var detailText: String {
    var parts = summary.routine.isWorkout ? ["Workout", summary.routine.schedule.title] : [summary.routine.schedule.title]
    if let progress = summary.weekProgress {
      parts.append("\(progress.done) of \(progress.target) this week")
    }
    if isSkipped {
      parts.append("Skipped today")
    }
    return parts.joined(separator: " · ")
  }

  private func fill(for mark: RoutineDayMark) -> Color {
    switch mark {
    case .done:
      return SerenityPalette.routineAccent
    case .skipped:
      return SerenityPalette.textSecondary.opacity(0.45)
    case .missed:
      return SerenityPalette.attention
    case .open:
      return .clear
    case .off:
      return SerenityPalette.border
    }
  }
}

struct RoutineEditorSheet: View {
  private enum Frequency: Hashable {
    case daily
    case timesPerWeek
    case weekdays
  }

  @Environment(\.dismiss) private var dismiss

  let routine: RoutineEntity?
  let onSave: (String, RoutineSchedule, RoutineTimeOfDay) -> Void
  /// Set by `withKind`: the editor then offers Routine or Workout and saves through this instead.
  private var onSaveWithKind: ((String, RoutineSchedule, RoutineTimeOfDay, RoutineKind, WorkoutStarter?) -> Void)?

  @State private var title: String
  @State private var frequency: Frequency
  @State private var timesPerWeek: Int
  @State private var weekdays: Set<Int>
  @State private var timeOfDay: RoutineTimeOfDay
  @State private var kind: RoutineKind
  @State private var starter: WorkoutStarter = .pushPullLegs

  init(routine: RoutineEntity?, onSave: @escaping (String, RoutineSchedule, RoutineTimeOfDay) -> Void) {
    self.routine = routine
    self.onSave = onSave
    _title = State(initialValue: routine?.title ?? "")
    _timeOfDay = State(initialValue: routine?.timeOfDay ?? .morning)
    _kind = State(initialValue: routine?.kind ?? .standard)
    switch routine?.schedule ?? .daily {
    case .daily:
      _frequency = State(initialValue: .daily)
      _timesPerWeek = State(initialValue: 3)
      _weekdays = State(initialValue: [2, 3, 4, 5, 6])
    case .timesPerWeek(let count):
      _frequency = State(initialValue: .timesPerWeek)
      _timesPerWeek = State(initialValue: count)
      _weekdays = State(initialValue: [2, 3, 4, 5, 6])
    case .weekdays(let days):
      _frequency = State(initialValue: .weekdays)
      _timesPerWeek = State(initialValue: 3)
      _weekdays = State(initialValue: Set(days))
    }
  }

  private var schedule: RoutineSchedule {
    switch frequency {
    case .daily:
      return .daily
    case .timesPerWeek:
      return .timesPerWeek(timesPerWeek)
    case .weekdays:
      return .weekdays(weekdays.sorted())
    }
  }

  private var canSave: Bool {
    !title.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty && (frequency != .weekdays || !weekdays.isEmpty)
  }

  func withKind(_ save: @escaping (String, RoutineSchedule, RoutineTimeOfDay, RoutineKind, WorkoutStarter?) -> Void) -> RoutineEditorSheet {
    var copy = self
    copy.onSaveWithKind = save
    return copy
  }

  var body: some View {
#if os(iOS)
    ScrollView { content }
#else
    content
#endif
  }

  private var content: some View {
    VStack(alignment: .leading, spacing: 22) {
      header

      if onSaveWithKind != nil {
        field("Kind") {
          HStack(spacing: 10) {
            RoutineKindCard(title: "Check-off", detail: "One tap a day marks it done.", selected: kind == .standard) { kind = .standard }
            RoutineKindCard(title: "Workout", detail: "Log sessions and sets. One tap still ticks it.", selected: kind == .workout, action: chooseWorkout)
          }
          .fixedSize(horizontal: false, vertical: true)
        }
      }

      if offersStarters {
#if os(macOS)
        HStack(alignment: .top, spacing: 24) {
          VStack(alignment: .leading, spacing: 22) { details }
            .frame(width: 400)
          startFrom
        }
#else
        details
        startFrom
#endif
      } else {
        details
      }

      footer
    }
    .padding(24)
#if os(macOS)
    .frame(minWidth: 420, idealWidth: offersStarters ? 860 : 560)
#endif
  }

  /// Only a new workout has nothing planned yet.
  private var offersStarters: Bool { routine == nil && onSaveWithKind != nil && kind == .workout }

  private var startFrom: some View {
    field("Start from") {
      VStack(spacing: 8) {
        ForEach(WorkoutStarter.allCases) { item in
          WorkoutStarterCard(starter: item, selected: starter == item) { starter = item }
        }
      }
    }
  }

  /// Few people train every day, so an untouched schedule becomes three times a week.
  private func chooseWorkout() {
    if routine == nil, kind != .workout {
      if title.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty { title = "Gym" }
      if frequency == .daily { frequency = .timesPerWeek }
    }
    kind = .workout
  }

  @ViewBuilder private var details: some View {
    field("Name") {
      TextField("Read, stretch, gym…", text: $title)
        .textFieldStyle(.plain)
        .font(SerenityType.bodyLarge)
        .serenityInputField()
    }

    field("How often") {
      VStack(alignment: .leading, spacing: 10) {
        RoutineSegmentedControl(
          options: [(Frequency.daily, "Every day"), (.timesPerWeek, "Times a week"), (.weekdays, "Set days")],
          selection: $frequency
        )
        switch frequency {
        case .daily:
          EmptyView()
        case .timesPerWeek:
          choiceRow(timesPerWeek == 1 ? "Once a week" : "\(timesPerWeek) times a week") {
            ForEach(1...7, id: \.self) { count in
              RoutineDayCircle(label: "\(count)", selected: timesPerWeek == count) { timesPerWeek = count }
                .accessibilityLabel(count == 1 ? "Once a week" : "\(count) times a week")
            }
          }
        case .weekdays:
          choiceRow(weekdays.isEmpty ? "Pick days" : (weekdays.count == 1 ? "1 day" : "\(weekdays.count) days")) {
            ForEach(Self.mondayFirst, id: \.self) { weekday in
              RoutineDayCircle(label: Self.dayInitial(weekday), selected: weekdays.contains(weekday)) {
                if weekdays.contains(weekday) {
                  weekdays.remove(weekday)
                } else {
                  weekdays.insert(weekday)
                }
              }
              .accessibilityLabel(Calendar.current.standaloneWeekdaySymbols[weekday - 1])
            }
          }
        }
      }
    }

    field("Time of day") {
      HStack(spacing: 8) {
        ForEach(RoutineTimeOfDay.allCases, id: \.self) { value in
          RoutineTimeTile(icon: Self.icon(for: value), title: value.title, selected: timeOfDay == value) { timeOfDay = value }
        }
      }
    }

  }

  @ViewBuilder private var footer: some View {
    HStack(alignment: .firstTextBaseline, spacing: 10) {
      Image(systemName: "checkmark")
        .font(SerenityType.scaledSystem(size: 13, weight: .bold))
        .foregroundStyle(SerenityPalette.routineAccent)
      Text(summary)
        .font(SerenityType.bodyMedium)
        .foregroundStyle(SerenityPalette.textPrimary)
        .fixedSize(horizontal: false, vertical: true)
    }
    .padding(.horizontal, 14)
    .padding(.vertical, 12)
    .frame(maxWidth: .infinity, alignment: .leading)
    .background(SerenityPalette.routineAccent.opacity(0.10), in: RoundedRectangle(cornerRadius: 12, style: .continuous))
    .overlay(RoundedRectangle(cornerRadius: 12, style: .continuous).stroke(SerenityPalette.routineAccent.opacity(0.30), lineWidth: 1))
    .accessibilityElement(children: .combine)

    VStack(spacing: 16) {
      Divider().overlay(SerenityPalette.thinBorder)
      HStack(spacing: 10) {
#if os(macOS)
        Text(routine == nil ? "⌘↩ to add · Esc to cancel" : "⌘↩ to save · Esc to cancel")
          .font(SerenityType.scaledSystem(size: 12))
          .foregroundStyle(SerenityPalette.textSecondary)
#endif
        Spacer(minLength: 0)
        Button("Cancel") {
          dismiss()
        }
        .buttonStyle(SerenitySecondaryButtonStyle())
        .hoverCursor(.pointingHand)
        .keyboardShortcut(.cancelAction)
        Button(offersStarters ? "Create and open" : routine == nil ? "Add routine" : "Save") {
          save()
        }
        .buttonStyle(SerenityPrimaryButtonStyle())
        .hoverCursor(.pointingHand)
        .disabled(!canSave)
        .keyboardShortcut(.return, modifiers: .command)
      }
    }
  }

  private var header: some View {
    HStack(spacing: 12) {
      Image(systemName: "arrow.clockwise")
        .font(SerenityType.scaledSystem(size: 16, weight: .semibold))
        .foregroundStyle(SerenityPalette.routineAccent)
        .frame(width: 36, height: 36)
        .background(SerenityPalette.routineAccent.opacity(0.16), in: RoundedRectangle(cornerRadius: 10, style: .continuous))
        .accessibilityHidden(true)
      VStack(alignment: .leading, spacing: 2) {
        Text(routine == nil ? "New routine" : "Edit routine")
          .font(SerenityType.sectionTitle)
        Text("Something you do on a rhythm")
          .font(SerenityType.scaledSystem(size: 13))
          .foregroundStyle(SerenityPalette.textSecondary)
      }
    }
  }

  private func save() {
    guard canSave else { return }
    if let onSaveWithKind {
      onSaveWithKind(title, schedule, timeOfDay, kind, offersStarters ? starter : nil)
    } else {
      onSave(title, schedule, timeOfDay)
    }
    dismiss()
  }

  /// The chosen settings read back as one sentence.
  private var summary: String {
    let trimmed = title.trimmingCharacters(in: .whitespacesAndNewlines)
    let name = trimmed.isEmpty ? "This routine" : trimmed
    let howOften: String
    switch frequency {
    case .daily:
      howOften = "every day"
    case .timesPerWeek:
      howOften = timesPerWeek == 1 ? "once a week" : "\(timesPerWeek) times a week"
    case .weekdays:
      let names = Self.mondayFirst.filter(weekdays.contains).map { Calendar.current.shortWeekdaySymbols[$0 - 1] }
      howOften = names.isEmpty ? "on no days yet" : "on " + names.joined(separator: ", ")
    }
    let when: String
    switch timeOfDay {
    case .morning: when = "in the morning"
    case .afternoon: when = "in the afternoon"
    case .evening: when = "in the evening"
    case .anytime: when = "any time of day"
    }
    let logs = onSaveWithKind != nil && kind == .workout ? " Logs sets." : ""
    return "\(name), \(howOften), \(when).\(logs)"
  }

  private static let mondayFirst = [2, 3, 4, 5, 6, 7, 1]

  private static func dayInitial(_ weekday: Int) -> String {
    Calendar.current.veryShortStandaloneWeekdaySymbols[weekday - 1]
  }

  private static func icon(for value: RoutineTimeOfDay) -> String {
    switch value {
    case .morning: return "sunrise"
    case .afternoon: return "sun.max"
    case .evening: return "moon"
    case .anytime: return "clock"
    }
  }

  /// Label on the left, choices on the right; stacks when the sheet is too narrow for one line.
  private func choiceRow<Choices: View>(_ label: String, @ViewBuilder choices: () -> Choices) -> some View {
    let circles = HStack(spacing: 6) { choices() }
    return ViewThatFits(in: .horizontal) {
      HStack(spacing: 12) {
        Text(label).font(SerenityType.bodyMedium.weight(.regular)).lineLimit(1)
        Spacer(minLength: 0)
        circles
      }
      VStack(alignment: .leading, spacing: 10) {
        Text(label).font(SerenityType.bodyMedium.weight(.regular))
        circles
      }
    }
    .padding(.horizontal, 14)
    .padding(.vertical, 12)
    .frame(maxWidth: .infinity, alignment: .leading)
    .background(SerenityPalette.panelBackgroundRaised, in: RoundedRectangle(cornerRadius: 12, style: .continuous))
    .overlay(RoundedRectangle(cornerRadius: 12, style: .continuous).stroke(SerenityPalette.thinBorder, lineWidth: 1))
  }

  private func field<Content: View>(_ label: String, @ViewBuilder content: () -> Content) -> some View {
    VStack(alignment: .leading, spacing: 9) {
      Text(label)
        .font(SerenityType.scaledSystem(size: 13, weight: .semibold))
        .foregroundStyle(SerenityPalette.textSecondary)
      content()
    }
  }
}

/// Equal-width segments with a clear selected state; the one choice control the routine sheet uses.
private struct RoutineSegmentedControl<Value: Hashable>: View {
  let options: [(Value, String)]
  @Binding var selection: Value

  var body: some View {
    HStack(spacing: 4) {
      ForEach(options, id: \.0) { value, label in
        let selected = selection == value
        Button {
          selection = value
        } label: {
          Text(label)
            .font(SerenityType.bodyMedium.weight(selected ? .semibold : .medium))
            .lineLimit(1)
            .minimumScaleFactor(0.8)
            .foregroundStyle(selected ? SerenityPalette.textOnInteractiveSurface : SerenityPalette.textSecondary)
            .frame(maxWidth: .infinity, minHeight: 38)
            .background(
              RoundedRectangle(cornerRadius: 9, style: .continuous)
                .fill(selected ? SerenityPalette.activeItemBackground : Color.clear)
            )
            .overlay(
              RoundedRectangle(cornerRadius: 9, style: .continuous)
                .stroke(selected ? SerenityPalette.accent.opacity(0.5) : Color.clear, lineWidth: 1)
            )
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .hoverCursor(.pointingHand)
        .accessibilityAddTraits(selected ? .isSelected : [])
      }
    }
    .padding(4)
    .background(SerenityPalette.inputBackground, in: RoundedRectangle(cornerRadius: 12, style: .continuous))
    .overlay(RoundedRectangle(cornerRadius: 12, style: .continuous).stroke(SerenityPalette.thinBorder, lineWidth: 1))
  }
}

private struct RoutineDayCircle: View {
  let label: String
  let selected: Bool
  let action: () -> Void

  var body: some View {
    Button(action: action) {
      Text(label)
        .font(SerenityType.scaledSystem(size: 13, weight: selected ? .semibold : .medium))
        .foregroundStyle(selected ? SerenityPalette.primaryActionForeground : SerenityPalette.textPrimary)
        .frame(width: 34, height: 34)
        .background(Circle().fill(selected ? SerenityPalette.primaryActionBackground : Color.clear))
        .overlay(Circle().stroke(selected ? Color.clear : SerenityPalette.border, lineWidth: 1))
        .contentShape(Circle())
    }
    .buttonStyle(.plain)
    .hoverCursor(.pointingHand)
    .accessibilityAddTraits(selected ? .isSelected : [])
  }
}

private struct RoutineTimeTile: View {
  let icon: String
  let title: String
  let selected: Bool
  let action: () -> Void

  var body: some View {
    Button(action: action) {
      VStack(spacing: 6) {
        Image(systemName: icon)
          .font(SerenityType.scaledSystem(size: 18, weight: .regular))
        Text(title)
          .font(SerenityType.scaledSystem(size: 13, weight: .medium))
          .lineLimit(1)
          .minimumScaleFactor(0.8)
      }
      .foregroundStyle(selected ? SerenityPalette.accent : SerenityPalette.textSecondary)
      .frame(maxWidth: .infinity, minHeight: 72)
      .background(
        RoundedRectangle(cornerRadius: 12, style: .continuous)
          .fill(selected ? SerenityPalette.activeItemBackground.opacity(0.55) : SerenityPalette.panelBackgroundRaised)
      )
      .overlay(
        RoundedRectangle(cornerRadius: 12, style: .continuous)
          .stroke(selected ? SerenityPalette.accent.opacity(0.6) : SerenityPalette.thinBorder, lineWidth: 1)
      )
      .contentShape(Rectangle())
    }
    .buttonStyle(.plain)
    .hoverCursor(.pointingHand)
    .accessibilityAddTraits(selected ? .isSelected : [])
  }
}

private struct RoutineKindCard: View {
  let title: String
  let detail: String
  let selected: Bool
  let action: () -> Void

  var body: some View {
    Button(action: action) {
      VStack(alignment: .leading, spacing: 6) {
        HStack {
          Text(title)
            .font(SerenityType.body.weight(.semibold))
            .foregroundStyle(SerenityPalette.textPrimary)
          Spacer(minLength: 8)
          Circle()
            .strokeBorder(selected ? SerenityPalette.accent : SerenityPalette.border, lineWidth: selected ? 5 : 1.5)
            .frame(width: 16, height: 16)
        }
        Text(detail)
          .font(SerenityType.scaledSystem(size: 13))
          .foregroundStyle(SerenityPalette.textSecondary)
          .multilineTextAlignment(.leading)
          .fixedSize(horizontal: false, vertical: true)
      }
      .padding(14)
      .frame(maxWidth: .infinity, minHeight: 72, alignment: .topLeading)
      .background(
        RoundedRectangle(cornerRadius: 12, style: .continuous)
          .fill(selected ? SerenityPalette.activeItemBackground.opacity(0.4) : SerenityPalette.panelBackgroundRaised)
      )
      .overlay(
        RoundedRectangle(cornerRadius: 12, style: .continuous)
          .stroke(selected ? SerenityPalette.accent.opacity(0.6) : SerenityPalette.thinBorder, lineWidth: 1)
      )
      .contentShape(Rectangle())
    }
    .buttonStyle(.plain)
    .hoverCursor(.pointingHand)
    .accessibilityAddTraits(selected ? .isSelected : [])
  }
}

private extension View {
  func routinePanel() -> some View {
    frame(maxWidth: .infinity, alignment: .leading)
      .background(SerenityPalette.panelBackground, in: RoundedRectangle(cornerRadius: 14, style: .continuous))
      .overlay(
        RoundedRectangle(cornerRadius: 14, style: .continuous)
          .stroke(SerenityPalette.border, lineWidth: 1)
      )
  }
}

private extension RoutineTimeOfDay {
  var title: String {
    switch self {
    case .morning:
      return "Morning"
    case .afternoon:
      return "Afternoon"
    case .evening:
      return "Evening"
    case .anytime:
      return "Anytime"
    }
  }
}

extension RoutineSchedule {
  var title: String {
    switch self {
    case .daily:
      return "Every day"
    case .timesPerWeek(let count):
      return "\(count) a week"
    case .weekdays(let days):
      let set = Set(days)
      if set == [2, 3, 4, 5, 6] { return "Weekdays" }
      if set == [1, 7] { return "Weekends" }
      return Self.orderedWeekdays().filter(set.contains).map(Self.shortWeekdaySymbol).joined(separator: ", ")
    }
  }

  /// Weekday numbers in the order the user's calendar starts its week.
  static func orderedWeekdays(calendar: Calendar = .current) -> [Int] {
    (0..<7).map { ((calendar.firstWeekday - 1 + $0) % 7) + 1 }
  }

  static func shortWeekdaySymbol(_ weekday: Int) -> String {
    Calendar.current.shortStandaloneWeekdaySymbols[(weekday - 1) % 7]
  }
}

// MARK: - Today

enum FocusBlockTiming {
  /// The block's length as planned, not counting pauses that pushed its end back.
  static func plannedSeconds(for block: FocusBlockEntity) -> Double {
    max(block.end.timeIntervalSince(block.start) - block.pausedSeconds, 0)
  }

  static func remainingSeconds(for block: FocusBlockEntity, now: Date) -> Double {
    plannedSeconds(for: block) - block.activeSeconds(at: now)
  }

  static func remainingText(for block: FocusBlockEntity, now: Date) -> String {
    if block.isOpenEnded {
      return "\(Int((block.activeSeconds(at: now) / 60).rounded(.down))) min so far"
    }
    let remaining = remainingSeconds(for: block, now: now) / 60
    if remaining >= 1 {
      return "\(Int(remaining.rounded())) min left"
    }
    return "\(Int((-remaining).rounded())) min over"
  }

  /// Counts down, then shows +mm:ss once the planned time is used up. With no set length it counts up.
  static func clockText(for block: FocusBlockEntity, now: Date) -> String {
    if block.isOpenEnded {
      return format(seconds: Int(block.activeSeconds(at: now).rounded(.down)))
    }
    let remaining = remainingSeconds(for: block, now: now)
    let text = format(seconds: Int(abs(remaining).rounded(.down)))
    return remaining < 0 ? "+" + text : text
  }

  private static func format(seconds: Int) -> String {
    if seconds >= 3600 {
      return String(format: "%d:%02d:%02d", seconds / 3600, seconds % 3600 / 60, seconds % 60)
    }
    return String(format: "%02d:%02d", seconds / 60, seconds % 60)
  }
}

struct TodayNeedsYouPanel: View {
  @EnvironmentObject private var appState: AppState
  @Environment(\.serenityCompactLayout) private var compactLayout
  let standupPending: Int
  @State private var showSlackProposals = false
  @State private var openRowID: String?

  var body: some View {
    let items = TodayBriefing.attentionItems(
      inboxCount: appState.inboxTasks.count,
      overdueCount: appState.overdueTasks.count,
      goalReports: appState.goalReports(),
      routineSummaries: appState.routineSummaries(),
      pendingProposals: appState.slackProposals.filter { $0.status == .pending }.count,
      standupPending: standupPending,
      shutdownDue: TodayBriefing.shutdownDue(lastShutdownDay: appState.lastShutdownDay, hours: appState.dayHours),
      weeklyReviewDue: appState.isWeeklyReviewDue,
      inboxTitles: appState.inboxTasks.prefix(2).map(\.title)
    ).filter { !appState.isAttentionSnoozed($0.id) }

    VStack(alignment: .leading, spacing: 14) {
      HStack(alignment: .firstTextBaseline) {
        Text("Needs you")
          .font(SerenityType.scaledSystem(size: 17, weight: .semibold))
        Spacer(minLength: 8)
        Text(items.isEmpty ? "Nothing is waiting on you" : "Why each one is here, not how late it is")
          .font(SerenityType.caption)
          .foregroundStyle(SerenityPalette.textSecondary)
      }

      if !items.isEmpty {
        LazyVGrid(columns: [GridItem(.adaptive(minimum: 300), spacing: 10)], alignment: .leading, spacing: 10) {
          ForEach(items) { item in
#if os(iOS)
            if compactLayout {
              touchAttentionCard(item)
            } else {
              attentionCard(item)
            }
#else
            attentionCard(item)
#endif
          }
        }
      }
    }
    .padding(18)
    .routinePanel()
    .sheet(isPresented: $showSlackProposals) {
      SlackProposalInboxView()
        .environmentObject(appState)
    }
  }

  private func attentionCard(_ item: AttentionItem) -> some View {
    HStack(alignment: .top, spacing: 12) {
      Image(systemName: icon(for: item.destination))
        .font(SerenityType.scaledSystem(size: 15, weight: .semibold))
        .foregroundStyle(item.isUrgent ? SerenityPalette.attention : SerenityPalette.textSecondary)
        .frame(width: 20)
        .padding(.top, 1)
        .accessibilityHidden(true)

      VStack(alignment: .leading, spacing: 3) {
        Text(item.title)
          .font(SerenityType.bodyMedium)
          .foregroundStyle(SerenityPalette.textPrimary)
        Text(item.reason)
          .font(SerenityType.caption)
          .foregroundStyle(SerenityPalette.textSecondary)
          .fixedSize(horizontal: false, vertical: true)
      }

      Spacer(minLength: 8)

      VStack(alignment: .trailing, spacing: 6) {
        Button(item.actionTitle) {
          open(item.destination)
        }
        .buttonStyle(.plain)
        .font(SerenityType.bodyMedium)
        .foregroundStyle(item.isUrgent ? SerenityPalette.attention : SerenityPalette.accent)
        .hoverCursor(.pointingHand)

        SnoozeMenu(subject: item.title) { day in
          appState.snoozeAttention(id: item.id, until: day)
        }
      }
    }
    .padding(14)
    .frame(maxWidth: .infinity, alignment: .leading)
    .background(
      RoundedRectangle(cornerRadius: 10, style: .continuous)
        .fill(item.isUrgent ? SerenityPalette.attention.opacity(0.08) : SerenityPalette.innerCardBackground)
    )
    .overlay(
      RoundedRectangle(cornerRadius: 10, style: .continuous)
        .stroke(item.isUrgent ? SerenityPalette.attention.opacity(0.18) : SerenityPalette.thinBorder, lineWidth: 1)
    )
  }

#if os(iOS)
  /// On a phone the whole card is the action, a chevron says it opens something, and Snooze
  /// sits behind a left swipe (or a long press) instead of taking room on every card.
  private func touchAttentionCard(_ item: AttentionItem) -> some View {
    let tomorrow = Snooze.tomorrow()
    let nextWeek = PhoneTaskList.nextWeek()
    // A tap gesture rather than a Button: a Button claims the touch and the swipe never starts.
    return HStack(alignment: .center, spacing: 12) {
        Image(systemName: icon(for: item.destination))
          .font(SerenityType.scaledSystem(size: 15, weight: .semibold))
          .foregroundStyle(item.isUrgent ? SerenityPalette.attention : SerenityPalette.textSecondary)
          .frame(width: 20)
          .accessibilityHidden(true)

        VStack(alignment: .leading, spacing: 3) {
          Text(item.title)
            .font(SerenityType.bodyMedium)
            .foregroundStyle(SerenityPalette.textPrimary)
            .multilineTextAlignment(.leading)
          Text(item.reason)
            .font(SerenityType.caption)
            .foregroundStyle(SerenityPalette.textSecondary)
            .multilineTextAlignment(.leading)
            .fixedSize(horizontal: false, vertical: true)
        }

        Spacer(minLength: 8)

        Image(systemName: "chevron.right")
          .font(SerenityType.scaledSystem(size: 13, weight: .semibold))
          .foregroundStyle(SerenityPalette.textSecondary.opacity(0.6))
          .accessibilityHidden(true)
      }
      .padding(14)
      .frame(maxWidth: .infinity, alignment: .leading)
      .background(item.isUrgent ? SerenityPalette.attention.opacity(0.08) : SerenityPalette.innerCardBackground)
      .contentShape(Rectangle())
      .onTapGesture {
        guard openRowID == nil else {
          openRowID = nil
          return
        }
        open(item.destination)
      }
      .accessibilityElement(children: .combine)
      .accessibilityAddTraits(.isButton)
      .accessibilityAction { open(item.destination) }
      .accessibilityHint(item.actionTitle)
    .accessibilityAction(named: "Snooze until tomorrow") { appState.snoozeAttention(id: item.id, until: tomorrow) }
    .accessibilityAction(named: "Snooze until next week") { appState.snoozeAttention(id: item.id, until: nextWeek) }
    .serenitySwipeActions(rowID: item.id, openRowID: $openRowID, actions: [
      SerenitySwipeAction(id: "tomorrow", title: "Tomorrow", systemImage: "moon.zzz", tint: SerenityPalette.accent) {
        appState.snoozeAttention(id: item.id, until: tomorrow)
      },
      SerenitySwipeAction(id: "next-week", title: "Next week", systemImage: "calendar", tint: Color.gray) {
        appState.snoozeAttention(id: item.id, until: nextWeek)
      },
    ])
    .clipShape(RoundedRectangle(cornerRadius: 10, style: .continuous))
    .overlay(
      RoundedRectangle(cornerRadius: 10, style: .continuous)
        .stroke(item.isUrgent ? SerenityPalette.attention.opacity(0.18) : SerenityPalette.thinBorder, lineWidth: 1)
        .allowsHitTesting(false)
    )
    .contextMenu {
      Button(item.actionTitle) { open(item.destination) }
      Button("Snooze until tomorrow") { appState.snoozeAttention(id: item.id, until: tomorrow) }
      Button("Snooze until next week") { appState.snoozeAttention(id: item.id, until: nextWeek) }
    }
  }
#endif

  private func icon(for destination: AttentionItem.Destination) -> String {
    switch destination {
    case .inbox:
      return "tray"
    case .overdue:
      return "calendar.badge.exclamationmark"
    case .goal:
      return "target"
    case .routine:
      return "repeat"
    case .slackProposals:
      return "bubble.left.and.bubble.right"
    case .standup:
      return "mic"
    case .shutdown:
      return "moon"
    case .weeklyReview:
      return "calendar.badge.checkmark"
    }
  }

  private func open(_ destination: AttentionItem.Destination) {
    switch destination {
    case .inbox:
      appState.isInboxTriagePresented = true
    case .shutdown:
      appState.isShutdownPresented = true
    case .weeklyReview:
      appState.setSection(.review)
    case .overdue:
      appState.openActionHub(filter: .overdue)
    case .slackProposals:
      showSlackProposals = true
    case .goal(let id):
      appState.focusedGoalID = id
      appState.setSection(.goals)
    case .routine(let id):
      appState.focusedRoutineID = id
      appState.setSection(.routines)
    case .standup:
      appState.setSection(.standup)
    }
  }
}

struct TodayPlanPanel: View {
  @EnvironmentObject private var appState: AppState
  @State private var showPlanFocus = false
  @State private var showStartFocus = false

  private let hourHeight: CGFloat = 52
  private let labelWidth: CGFloat = 52

  var body: some View {
    TimelineView(.periodic(from: .now, by: 60)) { context in
      content(now: context.date)
    }
    .sheet(isPresented: $showPlanFocus) {
      FocusPlanSheet(goals: appState.goals.filter { $0.status == .active }) { title, start, minutes, goalID in
        Task { await appState.planFocusBlock(title: title, start: start, minutes: minutes, goalId: goalID) }
      }
    }
  }

  private func focusButtons(now: Date) -> some View {
    HStack(spacing: 8) {
      if !appState.showsDayPlan(now: now) {
        Button {
          appState.planMyDay(now: now)
        } label: {
          Label("Plan my day", systemImage: "wand.and.stars")
        }
        .buttonStyle(SerenitySecondaryButtonStyle())
        .hoverCursor(.pointingHand)
      }

      Button {
        showPlanFocus = true
      } label: {
        Label("Plan focus", systemImage: "calendar.badge.plus")
      }
      .buttonStyle(SerenitySecondaryButtonStyle())
      .hoverCursor(.pointingHand)

      // While a session is under way its card carries the controls.
      if appState.activeFocusBlock == nil {
        Button("Start focus") {
          showStartFocus = true
        }
        .buttonStyle(SerenityPrimaryButtonStyle())
        .hoverCursor(.pointingHand)
        .popover(isPresented: $showStartFocus, arrowEdge: .bottom) {
          FocusStartPopover()
            .environmentObject(appState)
        }
      }
    }
  }

  private func content(now: Date) -> some View {
    let plan = TodayBriefing.planItems(tasks: appState.unsnoozedTasks, focusBlocks: appState.focusBlocks(on: now), day: now, now: now)
    let proposals = appState.focusProposals(now: now)
    let moves = appState.focusMoves(now: now)
    let hours = hourRange(for: plan.timed, now: now)

    return VStack(alignment: .leading, spacing: 14) {
      ViewThatFits(in: .horizontal) {
        HStack(alignment: .center) {
          Text("Plan")
            .font(SerenityType.scaledSystem(size: 17, weight: .semibold))
          Spacer(minLength: 8)
          focusButtons(now: now)
        }
        VStack(alignment: .leading, spacing: 10) {
          Text("Plan")
            .font(SerenityType.scaledSystem(size: 17, weight: .semibold))
          focusButtons(now: now)
        }
      }

      ForEach(moves) { move in
        FocusMoveCard(move: move)
      }
      if !proposals.isEmpty {
        FocusProposalsCard(proposals: proposals)
      } else if appState.dayPlanRequestedDay == RoutineDay.key(for: Calendar.current.startOfDay(for: now)) {
        Text("No room for another focus block before \(appState.dayHours.end.text()), or nothing open to focus on.")
          .font(SerenityType.body)
          .foregroundStyle(SerenityPalette.textSecondary)
      }

      if plan.timed.isEmpty && proposals.isEmpty {
        Text("Nothing has a time yet. Calendar events, timed tasks and focus blocks show up here.")
          .font(SerenityType.body)
          .foregroundStyle(SerenityPalette.textSecondary)
          .padding(.vertical, 8)
      } else {
        grid(plan.timed, ghosts: proposals, hours: hours, now: now)
        legend
      }

      if !plan.untimed.isEmpty {
        VStack(alignment: .leading, spacing: 8) {
          Text("Due today, no time")
            .font(SerenityType.caption)
            .foregroundStyle(SerenityPalette.textSecondary)
          ForEach(plan.untimed) { task in
            HStack(spacing: 10) {
              Button {
                Task { await appState.toggleTaskCompletion(id: task.id) }
              } label: {
                SerenityCheckbox(isOn: task.completed, size: 16)
              }
              .buttonStyle(.plain)
              .hoverCursor(.pointingHand)
              .accessibilityLabel(task.completed ? "Mark \(task.title) incomplete" : "Mark \(task.title) complete")
              Text(task.title)
                .font(SerenityType.body)
                .strikethrough(task.completed, color: SerenityPalette.textSecondary)
                .foregroundStyle(task.completed ? SerenityPalette.textSecondary : SerenityPalette.textPrimary)
                .lineLimit(1)
              Spacer(minLength: 8)
              FocusOnTaskButton(task: task)
            }
          }
        }
      }
    }
    .padding(18)
    .routinePanel()
  }

  private var legend: some View {
    HStack(spacing: 12) {
      legendSwatch("Focus", fill: SerenityPalette.panelBackgroundRaised, stroke: SerenityPalette.accent)
      legendSwatch("Calendar", fill: SerenityPalette.innerCardBackground, stroke: .clear)
      legendSwatch("Task", fill: .clear, stroke: SerenityPalette.border)
    }
    .font(SerenityType.caption)
    .foregroundStyle(SerenityPalette.textSecondary)
  }

  private func legendSwatch(_ title: String, fill: Color, stroke: Color) -> some View {
    HStack(spacing: 5) {
      RoundedRectangle(cornerRadius: 3, style: .continuous)
        .fill(fill)
        .overlay(RoundedRectangle(cornerRadius: 3, style: .continuous).strokeBorder(stroke, lineWidth: 1))
        .frame(width: 10, height: 10)
      Text(title)
    }
  }

  private func hourRange(for items: [PlanItem], now: Date) -> ClosedRange<Int> {
    let calendar = Calendar.current
    let startHours = items.map { calendar.component(.hour, from: $0.start) }
    let endHours = items.map { item -> Int in
      let parts = calendar.dateComponents([.hour, .minute], from: item.end)
      let hour = parts.hour ?? 0
      return calendar.isDate(item.end, inSameDayAs: item.start) ? hour + ((parts.minute ?? 0) > 0 ? 1 : 0) : 24
    }
    // The user's day by default, widened to fit anything outside it.
    let dayStart = appState.dayHours.start.hour
    let dayEnd = appState.dayHours.end.hour + (appState.dayHours.end.minute > 0 ? 1 : 0)
    let lower = min(startHours.min() ?? dayStart, dayStart)
    let upper = max(endHours.max() ?? dayEnd, dayEnd)
    return max(lower, 0)...min(upper, 24)
  }

  private func offset(for date: Date, hours: ClosedRange<Int>) -> CGFloat {
    let calendar = Calendar.current
    let parts = calendar.dateComponents([.hour, .minute], from: date)
    let value = Double(parts.hour ?? 0) + Double(parts.minute ?? 0) / 60 - Double(hours.lowerBound)
    return CGFloat(value) * hourHeight
  }

  private func grid(_ items: [PlanItem], ghosts: [FocusProposal], hours: ClosedRange<Int>, now: Date) -> some View {
    let height = CGFloat(hours.upperBound - hours.lowerBound) * hourHeight

    return GeometryReader { proxy in
      let lane = max(proxy.size.width - labelWidth, 80)
      ZStack(alignment: .topLeading) {
        ForEach(Array(hours), id: \.self) { hour in
          HStack(spacing: 6) {
            Text(hourLabel(hour))
              .font(SerenityType.caption)
              .foregroundStyle(SerenityPalette.textSecondary)
              .frame(width: labelWidth - 6, alignment: .leading)
            Rectangle()
              .fill(SerenityPalette.thinBorder)
              .frame(height: 1)
          }
          .offset(y: CGFloat(hour - hours.lowerBound) * hourHeight - 7)
        }

        ForEach(items) { item in
          let width = lane / CGFloat(item.columns)
          PlanBlock(item: item, block: focusBlock(for: item), now: now)
            .frame(
              width: max(width - 4, 40),
              height: max(offset(for: item.end, hours: hours) - offset(for: item.start, hours: hours) - 2, 24)
            )
            .offset(x: labelWidth + width * CGFloat(item.column), y: offset(for: item.start, hours: hours) + 1)
        }

        ForEach(ghosts) { proposal in
          GhostFocusBlock(proposal: proposal)
            .frame(
              width: max(lane - 4, 40),
              height: max(offset(for: proposal.end, hours: hours) - offset(for: proposal.start, hours: hours) - 2, 24)
            )
            .offset(x: labelWidth, y: offset(for: proposal.start, hours: hours) + 1)
        }

        if Calendar.current.isDateInToday(now), offset(for: now, hours: hours) >= 0, offset(for: now, hours: hours) <= height {
          HStack(spacing: 0) {
            Circle()
              .fill(SerenityPalette.attention)
              .frame(width: 8, height: 8)
            Rectangle()
              .fill(SerenityPalette.attention)
              .frame(height: 1.5)
          }
          .offset(x: labelWidth - 8, y: offset(for: now, hours: hours) - 4)
          .accessibilityLabel("Now, \(now.formatted(date: .omitted, time: .shortened))")
        }
      }
    }
    .frame(height: height + 8)
  }

  private func hourLabel(_ hour: Int) -> String {
    let date = Calendar.current.date(bySettingHour: hour % 24, minute: 0, second: 0, of: Date()) ?? Date()
    return date.formatted(.dateTime.hour())
  }

  private func focusBlock(for item: PlanItem) -> FocusBlockEntity? {
    guard item.kind == .focus else { return nil }
    return appState.focusBlocks.first { "focus-\($0.id)" == item.id }
  }
}

private struct PlanBlock: View {
  @EnvironmentObject private var appState: AppState
  @State private var showLink = false

  let item: PlanItem
  let block: FocusBlockEntity?
  let now: Date

  var body: some View {
    VStack(alignment: .leading, spacing: 4) {
      HStack(alignment: .firstTextBaseline, spacing: 6) {
        if item.kind == .focus {
          Text("Focus")
            .font(SerenityType.bodyMedium)
            .foregroundStyle(SerenityPalette.accent)
        }
        Text(item.title == "Focus" && item.kind == .focus ? "" : item.title)
          .font(SerenityType.bodyMedium)
          .strikethrough(item.isDone && item.kind != .focus, color: SerenityPalette.textSecondary)
          .foregroundStyle(item.isDone ? SerenityPalette.textSecondary : SerenityPalette.textPrimary)
          .lineLimit(1)
        Spacer(minLength: 4)
        Text(timeText)
          .font(SerenityType.caption)
          .foregroundStyle(SerenityPalette.textSecondary)
          .lineLimit(1)
      }
      if let block {
        focusControls(block)
      }
    }
    .padding(.horizontal, 10)
    .padding(.vertical, 6)
    .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
    .background(RoundedRectangle(cornerRadius: 7, style: .continuous).fill(fill))
    .overlay(RoundedRectangle(cornerRadius: 7, style: .continuous).strokeBorder(stroke, lineWidth: item.kind == .focus ? 1.5 : 1))
    .clipped()
  }

  private var timeText: String {
    "\(item.start.formatted(date: .omitted, time: .shortened))–\(item.end.formatted(date: .omitted, time: .shortened))"
  }

  private var fill: Color {
    switch item.kind {
    case .focus:
      return SerenityPalette.panelBackgroundRaised
    case .calendar:
      return SerenityPalette.innerCardBackground
    case .task:
      return .clear
    }
  }

  private var stroke: Color {
    switch item.kind {
    case .focus:
      return item.isDone ? SerenityPalette.border : SerenityPalette.accent
    case .calendar:
      return .clear
    case .task:
      return SerenityPalette.border
    }
  }

  @ViewBuilder
  private func focusControls(_ block: FocusBlockEntity) -> some View {
    HStack(spacing: 10) {
      switch block.status {
      case .planned:
        Button("Start") {
          Task { await appState.startFocusBlock(id: block.id) }
        }
        .buttonStyle(.plain)
        .foregroundStyle(SerenityPalette.accent)
        .hoverCursor(.pointingHand)
      case .running, .paused:
        Text(block.status == .paused ? "Paused · \(FocusBlockTiming.remainingText(for: block, now: now))" : FocusBlockTiming.remainingText(for: block, now: now))
          .foregroundStyle(SerenityPalette.textSecondary)
        Button("Finish") {
          Task { await appState.finishFocusBlock(id: block.id) }
        }
        .buttonStyle(.plain)
        .foregroundStyle(SerenityPalette.accent)
        .hoverCursor(.pointingHand)
      case .done:
        Text("Logged \(TodayBriefing.durationText(minutes: block.loggedMinutes))")
          .foregroundStyle(SerenityPalette.textSecondary)
      }
      if let summary = appState.focusLinkSummary(for: block) {
        Text(summary)
          .foregroundStyle(SerenityPalette.textSecondary)
          .lineLimit(1)
      }
      Spacer(minLength: 0)
      Button("Edit") {
        showLink = true
      }
      .buttonStyle(.plain)
      .foregroundStyle(SerenityPalette.accent)
      .hoverCursor(.pointingHand)
      .accessibilityLabel("Edit focus session")
      .sheet(isPresented: $showLink) {
        FocusEditSheet(blockID: block.id)
          .environmentObject(appState)
      }
    }
    .font(SerenityType.caption)
  }
}

private struct TodayGoalsCard: View {
  @EnvironmentObject private var appState: AppState

  var body: some View {
    let reviewInsight = appState.todayReviewInsight()
    let reports = appState.goalReports()
      .filter { $0.kind != .area && $0.goal.status == .active }
      .sorted { lhs, rhs in
        if lhs.needsAttention != rhs.needsAttention { return lhs.needsAttention }
        return lhs.fraction > rhs.fraction
      }
      .prefix(3)

    VStack(alignment: .leading, spacing: 14) {
      HStack(alignment: .firstTextBaseline) {
        Text("Goals on pace")
          .font(SerenityType.scaledSystem(size: 17, weight: .semibold))
        Spacer()
        Button("All goals") { appState.setSection(.goals) }
          .buttonStyle(.plain)
          .font(SerenityType.bodyMedium)
          .foregroundStyle(SerenityPalette.accent)
          .hoverCursor(.pointingHand)
      }

      if reports.isEmpty {
        Text("Set a goal and its pace shows up here.")
          .font(SerenityType.body)
          .foregroundStyle(SerenityPalette.textSecondary)
      } else {
        ForEach(Array(reports)) { report in
          HStack(alignment: .top, spacing: 10) {
            Button {
              appState.focusedGoalID = report.id
              appState.setSection(.goals)
            } label: {
              VStack(alignment: .leading, spacing: 6) {
                HStack(alignment: .firstTextBaseline) {
                  Text(report.goal.title)
                    .font(SerenityType.bodyMedium)
                    .foregroundStyle(SerenityPalette.textPrimary)
                    .lineLimit(1)
                  Spacer(minLength: 6)
                  Text(report.statusLabel)
                    .font(SerenityType.caption)
                    .foregroundStyle(report.statusTint)
                }
                GoalPaceBar(fraction: report.fraction, expected: report.isPaused ? nil : report.expectedFraction, tint: report.statusTint)
                Text(report.paceLine())
                  .font(SerenityType.caption)
                  .foregroundStyle(SerenityPalette.textSecondary)
                  .lineLimit(2)
                if let hint = reviewInsight.goalHints[report.id] {
                  TodayReviewHint(text: hint)
                }
              }
              .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .hoverCursor(.pointingHand)

            if report.isManual, !report.needsSetup {
              TodayGoalQuickLog(report: report)
            }
          }
        }
      }
    }
    .padding(18)
    .routinePanel()
  }
}

/// Logging a hand-tracked goal from Today: one tap for small counts, otherwise a few amounts.
private struct TodayGoalQuickLog: View {
  @EnvironmentObject private var appState: AppState
  let report: GoalReport
  @State private var open = false

  var body: some View {
    if report.logsByOne {
      Button("+1") {
        Task { await appState.checkInGoal(id: report.goal.id, amount: 1, note: nil) }
      }
      .buttonStyle(SerenitySecondaryButtonStyle())
      .hoverCursor(.pointingHand)
      .accessibilityLabel("Log one \(GoalReport.singular(report.unit)) for \(report.goal.title)")
    } else {
      Button {
        open = true
      } label: {
        Image(systemName: "plus")
          .font(SerenityType.scaledSystem(size: 12, weight: .semibold))
      }
      .buttonStyle(SerenitySecondaryButtonStyle())
      .hoverCursor(.pointingHand)
      .accessibilityLabel("Log progress for \(report.goal.title)")
      .popover(isPresented: $open, arrowEdge: .bottom) {
        VStack(alignment: .leading, spacing: 10) {
          Text("Log \(report.unit)")
            .font(SerenityType.bodyMedium)
          HStack(spacing: 8) {
            ForEach(report.logPresets, id: \.self) { preset in
              Button("+\(report.amountPhrase(preset))") {
                Task { await appState.checkInGoal(id: report.goal.id, amount: preset, note: nil) }
                open = false
              }
              .buttonStyle(SerenitySecondaryButtonStyle())
            }
          }
          Button("Other amount…") {
            open = false
            appState.focusedGoalID = report.id
            appState.setSection(.goals)
          }
          .buttonStyle(.plain)
          .font(SerenityType.caption.weight(.medium))
          .foregroundStyle(SerenityPalette.accent)
        }
        .padding(14)
      }
    }
  }
}

private struct TodayRoutinesCard: View {
  @EnvironmentObject private var appState: AppState

  var body: some View {
    let summaries = appState.routineSummaries().filter(\.isScheduledToday)
    let reviewInsight = appState.todayReviewInsight()

    VStack(alignment: .leading, spacing: 10) {
      HStack(alignment: .firstTextBaseline) {
        Text("Routines")
          .font(SerenityType.scaledSystem(size: 17, weight: .semibold))
        Spacer()
        Text("Open until 3 AM")
          .font(SerenityType.caption)
          .foregroundStyle(SerenityPalette.textSecondary)
      }

      if summaries.isEmpty {
        Button("Add a routine") { appState.setSection(.routines) }
          .buttonStyle(.plain)
          .font(SerenityType.bodyMedium)
          .foregroundStyle(SerenityPalette.accent)
          .hoverCursor(.pointingHand)
      } else {
        ForEach(summaries) { summary in
          HStack(spacing: 10) {
            Button {
              Task { await appState.toggleRoutineDone(id: summary.routine.id) }
            } label: {
              SerenityCheckbox(isOn: summary.today == .done, size: 20, style: .routine)
            }
            .buttonStyle(.plain)
            .hoverCursor(.pointingHand)
            .accessibilityLabel(summary.today == .done ? "Mark \(summary.routine.title) not done today" : "Mark \(summary.routine.title) done today")

            Text(summary.routine.title)
              .font(SerenityType.body)
              .lineLimit(1)
            Spacer(minLength: 6)
            Text(summary.streakLabel)
              .font(SerenityType.caption)
              .monospacedDigit()
              .foregroundStyle(summary.streak == 0 && summary.wasReset ? SerenityPalette.attention : SerenityPalette.textSecondary)
          }
          .frame(minHeight: 32)
          if let hint = reviewInsight.routineHints[summary.routine.id] {
            TodayReviewHint(text: hint.text, offerFindingId: hint.offerFindingId, weekKey: reviewInsight.weekKey)
              .padding(.leading, 30)
          }
        }
      }
    }
    .padding(18)
    .routinePanel()
  }
}

struct FocusPlanSheet: View {
  @Environment(\.dismiss) private var dismiss

  let goals: [GoalEntity]
  let onSave: (String, Date, Int, String?) -> Void

  @State private var title = ""
  @State private var start: Date = {
    let calendar = Calendar.current
    let now = Date()
    let minute = calendar.component(.minute, from: now)
    let rounded = calendar.date(byAdding: .minute, value: minute < 30 ? 30 - minute : 60 - minute, to: now) ?? now
    return calendar.date(bySetting: .second, value: 0, of: rounded) ?? rounded
  }()
  @State private var minutes = AppState.lastFocusMinutes ?? 50
  @State private var goalID: String?

  var body: some View {
    VStack(alignment: .leading, spacing: 16) {
      Text("Plan a focus block")
        .font(SerenityType.sectionTitle)

      field("What it's for") {
        TextField("Sync fixes", text: $title)
          .textFieldStyle(.plain)
          .serenityInputField()
      }

      field("Starts") {
        DatePicker("Starts", selection: $start, displayedComponents: [.date, .hourAndMinute])
          .labelsHidden()
      }
      field("Length") {
        FocusLengthPicker(
          minutes: Binding(get: { minutes }, set: { minutes = $0 ?? minutes }),
          allowsOpenEnded: false
        )
      }

      if !goals.isEmpty {
        field("Counts toward (optional)") {
          Picker("Goal", selection: $goalID) {
            Text("No goal").tag(String?.none)
            ForEach(goals) { goal in
              Text(goal.title).tag(Optional(goal.id))
            }
          }
          .labelsHidden()
        }
      }

      Text("Finished focus blocks log their minutes, which count toward any goal measured in focus time.")
        .font(SerenityType.caption)
        .foregroundStyle(SerenityPalette.textSecondary)

      HStack {
        Spacer()
        Button("Cancel") { dismiss() }
          .buttonStyle(SerenitySecondaryButtonStyle())
          .hoverCursor(.pointingHand)
        Button("Plan it") {
          onSave(title, start, minutes, goalID)
          dismiss()
        }
        .buttonStyle(SerenityPrimaryButtonStyle())
        .hoverCursor(.pointingHand)
        .keyboardShortcut(.defaultAction)
      }
    }
    .padding(20)
    .frame(minWidth: 440)
  }

  private func field<Content: View>(_ label: String, @ViewBuilder content: () -> Content) -> some View {
    VStack(alignment: .leading, spacing: 7) {
      Text(label)
        .font(SerenityType.caption)
        .foregroundStyle(SerenityPalette.textSecondary)
      content()
    }
  }
}

// MARK: - Voice capture

extension Notification.Name {
  /// Posted by the Mac's global shortcut when a press or a released hold should end the recording.
  static let voiceCaptureFinishRequested = Notification.Name("Serenity.voiceCaptureFinishRequested")
}

struct VoiceCaptureView: View {
  private enum Phase: Equatable {
    case idle
    case recording
    case transcribing
    case splitting
    case review
    case failed(String)
  }

  @EnvironmentObject private var appState: AppState
  @StateObject private var recorder = VoiceRecorder()

  let onClose: () -> Void

  @State private var phase: Phase = .idle
  @State private var transcript = ""
  @State private var items: [VoiceCaptureItem] = []
  @State private var splitProblem: String?
  @State private var saving = false
  @State private var showTranscript = false
  @State private var engine: VoiceTranscriptionEngine?
  @State private var fallbackReason: String?

  var body: some View {
    VStack(alignment: .leading, spacing: 16) {
      header

      if let meeting = appState.meetingFollowUp {
        Text("\(meeting.detail) · ended \(meeting.end.formatted(date: .omitted, time: .shortened))")
          .font(SerenityType.caption)
          .foregroundStyle(SerenityPalette.textSecondary)
      }

      switch phase {
      case .idle, .recording:
        recordingBody
      case .transcribing, .splitting:
        HStack(spacing: 12) {
          ProgressView()
            .controlSize(.small)
          Text(phase == .transcribing ? "Transcribing…" : "Sorting what you said…")
            .font(SerenityType.body)
            .foregroundStyle(SerenityPalette.textSecondary)
        }
        .frame(maxWidth: .infinity, minHeight: 120)
      case .review:
        reviewBody
      case .failed(let message):
        VStack(alignment: .leading, spacing: 14) {
          Text(message)
            .font(SerenityType.body)
            .foregroundStyle(SerenityPalette.textPrimary)
            .fixedSize(horizontal: false, vertical: true)
          HStack {
            Spacer()
            Button("Close", action: onClose)
              .buttonStyle(SerenitySecondaryButtonStyle())
              .hoverCursor(.pointingHand)
            Button("Try again") { Task { await begin() } }
              .buttonStyle(SerenityPrimaryButtonStyle())
              .hoverCursor(.pointingHand)
          }
        }
      }
    }
    .padding(20)
    .frame(minWidth: 480, idealWidth: 560, maxWidth: 720, alignment: .topLeading)
    .background(SerenityPalette.panelBackground)
    .task {
      await begin()
    }
    .onDisappear {
      if recorder.isRecording { recorder.cancel() }
      appState.meetingFollowUp = nil
    }
    .onReceive(NotificationCenter.default.publisher(for: .voiceCaptureFinishRequested)) { _ in
      if phase == .recording { finish() }
    }
  }

  private var header: some View {
    HStack(spacing: 10) {
      Circle()
        .fill(phase == .recording ? SerenityPalette.attention : SerenityPalette.textSecondary.opacity(0.5))
        .frame(width: 9, height: 9)
      Text(title)
        .font(SerenityType.bodyLarge.weight(.semibold))
      if phase == .recording {
        Text(Self.elapsedText(recorder.elapsed))
          .font(SerenityType.body)
          .monospacedDigit()
          .foregroundStyle(SerenityPalette.textSecondary)
      }
      Spacer()
      Text(engine?.label ?? VoiceTranscriptionSettings.model.rawValue)
        .font(SerenityType.caption)
        .foregroundStyle(SerenityPalette.textSecondary)
        .padding(.horizontal, 8)
        .padding(.vertical, 3)
        .background(Capsule().fill(SerenityPalette.panelBackgroundRaised))
      Button {
        recorder.cancel()
        onClose()
      } label: {
        Image(systemName: "xmark")
          .font(SerenityType.scaledSystem(size: 11, weight: .semibold))
          .foregroundStyle(SerenityPalette.textSecondary)
          .frame(width: 24, height: 24)
      }
      .buttonStyle(.plain)
      .hoverCursor(.pointingHand)
      .accessibilityLabel("Close voice capture")
      .keyboardShortcut(.cancelAction)
    }
  }

  private var title: String {
    if let meeting = appState.meetingFollowUp, phase == .idle || phase == .recording {
      return "Anything from \(meeting.title)?"
    }
    switch phase {
    case .idle:
      return "Voice capture"
    case .recording:
      return "Listening"
    case .transcribing, .splitting:
      return "Working on it"
    case .review:
      return items.count == 1 ? "1 thing heard" : "\(items.count) things heard"
    case .failed:
      return "Voice capture"
    }
  }

  private var recordingBody: some View {
    VStack(alignment: .leading, spacing: 16) {
      HStack(alignment: .center, spacing: 3) {
        ForEach(Array(recorder.levels.enumerated()), id: \.offset) { _, level in
          Capsule()
            .fill(phase == .recording ? SerenityPalette.accent : SerenityPalette.border)
            .frame(maxWidth: .infinity)
            .frame(height: max(4, 56 * level))
        }
      }
      .frame(height: 56)
      .animation(.linear(duration: 0.08), value: recorder.levels)
      .accessibilityHidden(true)

      Text(appState.meetingFollowUp == nil
        ? "Say several things at once: a task with a day, how far you ran, how you feel. Serenity sorts them before anything is saved."
        : "Say what came out of it: what you owe, what to check, what to book. Nothing is saved until you add it.")
        .font(SerenityType.body)
        .foregroundStyle(SerenityPalette.textSecondary)
        .fixedSize(horizontal: false, vertical: true)

      HStack {
#if os(macOS)
        Text("Press Option-Space again, or let go after holding it, to stop.")
          .font(SerenityType.caption)
          .foregroundStyle(SerenityPalette.textSecondary)
#endif
        Spacer()
        Button("Cancel") {
          recorder.cancel()
          onClose()
        }
        .buttonStyle(SerenitySecondaryButtonStyle())
        .hoverCursor(.pointingHand)
        Button("Stop and sort") {
          finish()
        }
        .buttonStyle(SerenityPrimaryButtonStyle())
        .hoverCursor(.pointingHand)
        .disabled(phase != .recording)
        .keyboardShortcut(.defaultAction)
      }
    }
  }

  private var reviewBody: some View {
    VStack(alignment: .leading, spacing: 12) {
      if case .apple(let onDevice) = engine {
        Label(
          "\(onDevice ? "Transcribed on this device" : "Transcribed by Apple dictation")\(fallbackReason.map { " · \($0)" } ?? "")",
          systemImage: "waveform"
        )
        .font(SerenityType.caption)
        .foregroundStyle(SerenityPalette.textSecondary)
        .fixedSize(horizontal: false, vertical: true)
      }

      if let splitProblem {
        Text(splitProblem)
          .font(SerenityType.caption)
          .foregroundStyle(SerenityPalette.attention)
      }

      VStack(spacing: 8) {
        ForEach($items) { $item in
          VoiceCaptureItemRow(item: $item)
        }
      }

      Button(showTranscript ? "Hide transcript" : "Show transcript") {
        showTranscript.toggle()
      }
      .buttonStyle(.plain)
      .font(SerenityType.caption)
      .foregroundStyle(SerenityPalette.accent)
      .hoverCursor(.pointingHand)

      if showTranscript {
        Text(transcript)
          .font(SerenityType.body)
          .foregroundStyle(SerenityPalette.textSecondary)
          .textSelection(.enabled)
          .fixedSize(horizontal: false, vertical: true)
      }

      if let meeting = appState.meetingFollowUp {
        Text("Each task notes it came from \(meeting.title).")
          .font(SerenityType.caption)
          .foregroundStyle(SerenityPalette.textSecondary)
      }

      HStack(spacing: 8) {
        Button("Record again") {
          Task { await begin() }
        }
        .buttonStyle(SerenitySecondaryButtonStyle())
        .hoverCursor(.pointingHand)
        Spacer()
        Button(appState.meetingFollowUp == nil ? "Discard" : "Nothing came up") { onClose() }
          .buttonStyle(SerenitySecondaryButtonStyle())
          .hoverCursor(.pointingHand)
        Button(saveTitle) {
          saving = true
          let chosen = items
          Task {
            await appState.saveVoiceCaptureItems(chosen)
            saving = false
            onClose()
          }
        }
        .buttonStyle(SerenityPrimaryButtonStyle())
        .hoverCursor(.pointingHand)
        .disabled(saving || !items.contains(where: \.include))
        .keyboardShortcut(.defaultAction)
      }
    }
  }

  private var saveTitle: String {
    let count = items.filter(\.include).count
    if appState.meetingFollowUp != nil {
      return count == 1 ? "Add 1 task" : "Add \(count) tasks"
    }
    return count == 1 ? "Save 1" : "Save \(count)"
  }

  private func begin() async {
    transcript = ""
    items = []
    splitProblem = nil
    engine = nil
    fallbackReason = nil
    guard await VoiceRecorder.requestPermission() else {
      phase = .failed("Serenity doesn't have microphone access. Allow it in System Settings > Privacy & Security > Microphone, then try again.")
      return
    }
    do {
      try recorder.start()
      phase = .recording
    } catch {
      phase = .failed("Recording could not start: \(error.localizedDescription)")
    }
  }

  private func finish() {
    guard let url = recorder.stop() else { return }
    phase = .transcribing
    Task {
      do {
        let result = try await appState.transcribeVoiceCapture(fileURL: url)
        let text = result.text
        transcript = text
        engine = result.engine
        fallbackReason = result.fallbackReason
        phase = .splitting
        do {
          items = try await appState.splitVoiceCapture(transcript: text)
        } catch {
          items = VoiceGoalMatcher.split(text, goals: appState.voiceCaptureContext.goals)
          splitProblem = "Couldn't sort it with your AI provider (\(error.localizedDescription)), so goal check-ins were matched by unit and the rest is one task you can edit."
        }
        phase = .review
      } catch {
        phase = .failed(error.localizedDescription)
      }
    }
  }

  static func elapsedText(_ interval: TimeInterval) -> String {
    let seconds = Int(interval)
    return String(format: "%d:%02d", seconds / 60, seconds % 60)
  }
}

struct VoiceCaptureItemRow: View {
  @EnvironmentObject private var appState: AppState
  @Binding var item: VoiceCaptureItem
  var tasksOnly = false

  var body: some View {
    HStack(alignment: .top, spacing: 12) {
      Button {
        item.include.toggle()
      } label: {
        SerenityCheckbox(isOn: item.include, size: 18)
      }
      .buttonStyle(.plain)
      .hoverCursor(.pointingHand)
      .padding(.top, 4)
      .accessibilityLabel(item.include ? "Leave this out" : "Include this")

      VStack(alignment: .leading, spacing: 8) {
        HStack(spacing: 8) {
          if !tasksOnly {
            Picker("Kind", selection: kindBinding) {
              Text("Task").tag(VoiceCaptureItem.Kind.task)
              Text("Journal").tag(VoiceCaptureItem.Kind.journal)
              if !appState.voiceCaptureContext.goals.isEmpty {
                Text("Goal check-in").tag(VoiceCaptureItem.Kind.goalCheckIn)
              }
              if !appState.voiceCaptureContext.routines.isEmpty {
                Text("Routine done").tag(VoiceCaptureItem.Kind.routineDone)
              }
              if item.taskId != nil {
                Text("Task done").tag(VoiceCaptureItem.Kind.taskDone)
              }
            }
            .labelsHidden()
            .fixedSize()
          }

          TextField(placeholder, text: $item.text, axis: .vertical)
            .textFieldStyle(.plain)
            .serenityInputField()
        }

        detail
      }
    }
    .padding(12)
    .background(RoundedRectangle(cornerRadius: 10, style: .continuous).fill(SerenityPalette.innerCardBackground))
    .opacity(item.include ? 1 : 0.55)
  }

  private var placeholder: String {
    switch item.kind {
    case .task:
      return "Task"
    case .journal:
      return "Journal line"
    case .goalCheckIn, .routineDone:
      return "Note (optional)"
    case .taskDone:
      return "The task that is done"
    }
  }

  private var kindBinding: Binding<VoiceCaptureItem.Kind> {
    Binding(
      get: { item.kind },
      set: { kind in
        item.kind = kind
        let context = appState.voiceCaptureContext
        if kind == .goalCheckIn, item.goalId == nil { item.goalId = context.goals.first?.id }
        if kind == .routineDone, item.routineId == nil { item.routineId = context.routines.first?.id }
      }
    )
  }

  @ViewBuilder
  private var detail: some View {
    let context = appState.voiceCaptureContext
    switch item.kind {
    case .task:
      HStack(spacing: 8) {
        if let due = item.dueDate {
          Text(item.hasTime ? due.formatted(.dateTime.weekday(.abbreviated).day().month(.abbreviated).hour().minute()) : due.formatted(.dateTime.weekday(.abbreviated).day().month(.abbreviated)))
            .font(SerenityType.caption)
          Button {
            item.dueDate = nil
            item.hasTime = false
          } label: {
            Image(systemName: "xmark.circle.fill")
              .font(SerenityType.caption)
              .foregroundStyle(SerenityPalette.textSecondary)
          }
          .buttonStyle(.plain)
          .accessibilityLabel("Remove date")
        }
        Picker("Project", selection: $item.projectId) {
          Text("No project").tag(String?.none)
          ForEach(context.projects, id: \.id) { project in
            Text(project.name).tag(Optional(project.id))
          }
        }
        .labelsHidden()
        .fixedSize()
      }
      .foregroundStyle(SerenityPalette.textSecondary)
    case .journal, .taskDone:
      EmptyView()
    case .goalCheckIn:
      HStack(spacing: 8) {
        Picker("Goal", selection: $item.goalId) {
          ForEach(context.goals, id: \.id) { goal in
            Text(goal.title).tag(Optional(goal.id))
          }
        }
        .labelsHidden()
        .fixedSize()
        TextField("Amount", value: $item.amount, format: .number)
          .textFieldStyle(.plain)
          .serenityInputField()
          .frame(width: 100)
        if let unit = context.goals.first(where: { $0.id == item.goalId })?.unit, !unit.isEmpty {
          Text(unit)
            .font(SerenityType.caption)
            .foregroundStyle(SerenityPalette.textSecondary)
        }
      }
    case .routineDone:
      Picker("Routine", selection: $item.routineId) {
        ForEach(context.routines, id: \.id) { routine in
          Text(routine.title).tag(Optional(routine.id))
        }
      }
      .labelsHidden()
      .fixedSize()
    }
  }
}

// MARK: - Sorting, shutdown and weekly review

private struct TodayTopThreeCard: View {
  @EnvironmentObject private var appState: AppState

  var body: some View {
    let tasks = appState.topThreeTasks()
    if !tasks.isEmpty {
      VStack(alignment: .leading, spacing: 10) {
        Text("Top three")
          .font(SerenityType.scaledSystem(size: 17, weight: .semibold))
        ForEach(tasks) { task in
          HStack(spacing: 10) {
            Button {
              Task { await appState.toggleTaskCompletion(id: task.id) }
            } label: {
              SerenityCheckbox(isOn: task.completed)
            }
            .buttonStyle(.plain)
            .hoverCursor(.pointingHand)
            .accessibilityLabel(task.completed ? "Mark \(task.title) incomplete" : "Mark \(task.title) complete")
            Text(task.title)
              .font(SerenityType.body)
              .strikethrough(task.completed, color: SerenityPalette.textSecondary)
              .foregroundStyle(task.completed ? SerenityPalette.textSecondary : SerenityPalette.textPrimary)
              .lineLimit(2)
            Spacer(minLength: 8)
            FocusOnTaskButton(task: task)
          }
          .frame(minHeight: 32)
        }
      }
      .padding(18)
      .routinePanel()
    }
  }
}

private struct TodayShutdownCard: View {
  @EnvironmentObject private var appState: AppState

  var body: some View {
    VStack(alignment: .leading, spacing: 10) {
      HStack(spacing: 8) {
        Image(systemName: "moon")
          .foregroundStyle(SerenityPalette.textSecondary)
          .accessibilityHidden(true)
        Text(appState.isShutdownDone ? "Day closed" : "Evening shutdown")
          .font(SerenityType.scaledSystem(size: 17, weight: .semibold))
      }
      Text(appState.isShutdownDone
        ? "Tomorrow's top three are set. Anything you capture now lands in tomorrow's inbox."
        : "Settle today's open tasks, pick tomorrow's top three, and leave one line for the journal.")
        .font(SerenityType.body)
        .foregroundStyle(SerenityPalette.textSecondary)
        .fixedSize(horizontal: false, vertical: true)
      Button(appState.isShutdownDone ? "Run it again" : "Start shutdown") {
        appState.isShutdownPresented = true
      }
      .buttonStyle(SerenitySecondaryButtonStyle())
      .hoverCursor(.pointingHand)
    }
    .padding(18)
    .routinePanel()
  }
}

/// Hides something until tomorrow, next week or a picked day; it comes back on its own.
private struct SnoozeMenu: View {
  let subject: String
  var iconOnly = false
  let onSnooze: (Date) -> Void

  @State private var pickingDay = false
  @State private var pickedDay = Snooze.tomorrow()

  var body: some View {
    Group {
      if iconOnly {
        Menu {
          choices
        } label: {
          Image(systemName: "moon.zzz")
            .font(SerenityType.scaledSystem(size: 13, weight: .medium))
            .foregroundStyle(SerenityPalette.textSecondary)
            .frame(width: 22, height: 22)
            .contentShape(Rectangle())
        }
        // The borderless style redraws an icon in the accent on the Mac.
        .menuStyle(.button)
        .buttonStyle(.plain)
        .help("Snooze")
      } else {
        Menu {
          choices
        } label: {
          Label("Snooze", systemImage: "moon.zzz")
            .font(SerenityType.caption)
            .foregroundStyle(SerenityPalette.textSecondary)
        }
        .menuStyle(.borderlessButton)
      }
    }
    .menuIndicator(.hidden)
    .fixedSize()
    .hoverCursor(.pointingHand)
    .accessibilityLabel("Snooze \(subject)")
    .sheet(isPresented: $pickingDay) {
      VStack(alignment: .leading, spacing: 14) {
        Text("Snooze until")
          .font(SerenityType.sectionTitle)
        DatePicker("Day", selection: $pickedDay, in: Snooze.tomorrow()..., displayedComponents: .date)
          .datePickerStyle(.graphical)
          .labelsHidden()
        HStack {
          Spacer()
          Button("Cancel") { pickingDay = false }
            .buttonStyle(SerenitySecondaryButtonStyle())
            .keyboardShortcut(.cancelAction)
          Button("Snooze") {
            onSnooze(pickedDay)
            pickingDay = false
          }
          .buttonStyle(SerenityPrimaryButtonStyle())
          .keyboardShortcut(.defaultAction)
        }
      }
      .padding(20)
      .frame(minWidth: 320)
    }
  }

  @ViewBuilder
  private var choices: some View {
    Button("Tomorrow") { onSnooze(Snooze.tomorrow()) }
    Button("Next week") { onSnooze(Snooze.nextWeek()) }
    Button("Pick a day…") {
      pickedDay = Snooze.tomorrow()
      pickingDay = true
    }
  }
}

/// Buttons that move a task to a day, shared by triage and shutdown.
private struct TaskDayButtons: View {
  @EnvironmentObject private var appState: AppState
  let task: TaskEntity
  var includesToday = true
  var includesSomeday = false

  var body: some View {
    let calendar = Calendar.current
    let today = calendar.startOfDay(for: Date())
    let tomorrow = calendar.date(byAdding: .day, value: 1, to: today) ?? today
    let nextWeek = WeeklyReview.nextMonday(after: tomorrow)

    HStack(spacing: 6) {
      if includesToday {
        dayButton("Today", day: today)
      }
      dayButton("Tomorrow", day: tomorrow)
      dayButton("Next week", day: nextWeek)
      if includesSomeday {
        Button("Someday") {
          Task { await appState.keepTaskForSomeday(id: task.id) }
        }
        .buttonStyle(SerenityPillButtonStyle(selected: false))
        .hoverCursor(.pointingHand)
      }
    }
  }

  private func dayButton(_ title: String, day: Date) -> some View {
    Button(title) {
      Task { await appState.scheduleTask(id: task.id, on: day) }
    }
    .buttonStyle(SerenityPillButtonStyle(selected: false))
    .hoverCursor(.pointingHand)
  }
}

private struct InboxTriageSheet: View {
  @EnvironmentObject private var appState: AppState
  @Environment(\.dismiss) private var dismiss

  var body: some View {
    let tasks = appState.inboxTasks

    VStack(alignment: .leading, spacing: 16) {
      HStack {
        VStack(alignment: .leading, spacing: 2) {
          Text("Sort the inbox")
            .font(SerenityType.sectionTitle)
          Text(tasks.isEmpty ? "Nothing left to sort." : "Give each one a day, keep it for someday, or let it go.")
            .font(SerenityType.body)
            .foregroundStyle(SerenityPalette.textSecondary)
        }
        Spacer()
        Button("Done") { dismiss() }
          .buttonStyle(SerenityPrimaryButtonStyle())
          .hoverCursor(.pointingHand)
          .keyboardShortcut(.defaultAction)
      }

      if tasks.isEmpty {
        VStack(spacing: 8) {
          Image(systemName: "tray")
            .font(SerenityType.scaledSystem(size: 28, weight: .regular))
            .foregroundStyle(SerenityPalette.textSecondary.opacity(0.65))
          Text("Inbox clear")
            .font(SerenityType.bodyLarge.weight(.medium))
        }
        .frame(maxWidth: .infinity)
        .padding(.vertical, 28)
      } else {
        ScrollView {
          VStack(spacing: 10) {
            ForEach(tasks) { task in
              triageRow(task)
            }
          }
        }
        .frame(minHeight: 200, maxHeight: 460)
      }
    }
    .padding(20)
    .frame(minWidth: 560)
  }

  private func triageRow(_ task: TaskEntity) -> some View {
    VStack(alignment: .leading, spacing: 10) {
      HStack(alignment: .firstTextBaseline) {
        Text(task.title)
          .font(SerenityType.bodyLarge.weight(.medium))
          .lineLimit(2)
        Spacer(minLength: 8)
        Text(SerenityDateText.elapsed(task.createdAt))
          .font(SerenityType.caption)
          .foregroundStyle(SerenityPalette.textSecondary)
      }
      HStack(spacing: 8) {
        TaskDayButtons(task: task, includesSomeday: true)
        SnoozeMenu(subject: task.title) { day in
          Task { await appState.snoozeTask(id: task.id, until: day) }
        }
        Spacer(minLength: 8)
        Picker("Project", selection: Binding(
          get: { task.projectId },
          set: { projectID in Task { await appState.setTaskProject(id: task.id, projectID: projectID) } }
        )) {
          Text("No project").tag(String?.none)
          ForEach(appState.projects.filter { !$0.archived }) { project in
            Text(project.name).tag(Optional(project.id))
          }
        }
        .labelsHidden()
        .fixedSize()
        Button {
          Task { await appState.toggleTaskCompletion(id: task.id) }
        } label: {
          Image(systemName: "checkmark")
        }
        .buttonStyle(.borderless)
        .hoverCursor(.pointingHand)
        .accessibilityLabel("Mark \(task.title) done")
        Button(role: .destructive) {
          Task { await appState.deleteTask(id: task.id) }
        } label: {
          Image(systemName: "trash")
        }
        .buttonStyle(.borderless)
        .hoverCursor(.pointingHand)
        .accessibilityLabel("Delete \(task.title)")
      }
    }
    .padding(14)
    .background(RoundedRectangle(cornerRadius: 10, style: .continuous).fill(SerenityPalette.innerCardBackground))
  }
}

private struct ShutdownSheet: View {
  @EnvironmentObject private var appState: AppState
  @Environment(\.dismiss) private var dismiss
  @Environment(\.serenityCompactLayout) private var compactLayout

  @State private var topThree: [String] = []
  @State private var journalLine = ""
  @State private var finishing = false
  @State private var stepsHeight: CGFloat = 0

  /// Past this the steps scroll, so a long list of open tasks keeps the buttons on screen.
  private static let tallestSteps: CGFloat = 520

  private var tomorrow: Date {
    Calendar.current.date(byAdding: .day, value: 1, to: Calendar.current.startOfDay(for: Date())) ?? Date()
  }

  var body: some View {
    Group {
#if os(iOS)
      if compactLayout {
        phoneBody
      } else {
        regularBody
      }
#else
      regularBody
#endif
    }
    .onAppear {
      topThree = appState.topThreeTasks(on: tomorrow).map(\.id)
    }
  }

  private var regularBody: some View {
    VStack(alignment: .leading, spacing: 18) {
      Text("Close out the day")
        .font(SerenityType.sectionTitle)
      ScrollView {
        steps
          .frame(maxWidth: .infinity, alignment: .leading)
          .onGeometryChange(for: CGFloat.self) { $0.size.height } action: { stepsHeight = $0 }
      }
      .frame(height: min(stepsHeight, Self.tallestSteps))
      HStack {
        Spacer()
        Button("Not now") { dismiss() }
          .buttonStyle(SerenitySecondaryButtonStyle())
          .hoverCursor(.pointingHand)
        Button("Close the day") { finish() }
          .buttonStyle(SerenityPrimaryButtonStyle())
          .hoverCursor(.pointingHand)
          .disabled(finishing)
          .keyboardShortcut(.defaultAction)
      }
    }
    .padding(20)
    .frame(minWidth: 560)
  }

#if os(iOS)
  private var phoneBody: some View {
    NavigationStack {
      ScrollView {
        steps
          .padding(20)
      }
      .scrollDismissesKeyboard(.interactively)
      .navigationTitle("End of day")
      .navigationBarTitleDisplayMode(.inline)
      .toolbar {
        ToolbarItem(placement: .cancellationAction) {
          Button("Not now") { dismiss() }
        }
        ToolbarItem(placement: .confirmationAction) {
          Button("Close the day") { finish() }
            .disabled(finishing)
        }
      }
    }
    .presentationDragIndicator(.visible)
  }
#endif

  private var steps: some View {
    let open = (appState.overdueTasks + appState.todayTasks.filter { !$0.completed })
    let candidates = appState.tasks
      .filter { !$0.completed }
      .sorted { ($0.dueDate ?? .distantFuture) < ($1.dueDate ?? .distantFuture) }

    return VStack(alignment: .leading, spacing: 18) {
      step(1, "Settle what's still open") {
        if open.isEmpty {
          Text("Nothing dated today is left open.")
            .font(SerenityType.body)
            .foregroundStyle(SerenityPalette.textSecondary)
        } else {
          VStack(alignment: .leading, spacing: compactLayout ? 14 : 8) {
            ForEach(open) { task in
              openRow(task)
            }
          }
        }
      }

      step(2, "Pick tomorrow's top three") {
        VStack(alignment: .leading, spacing: compactLayout ? 0 : 6) {
          ForEach(candidates.prefix(12)) { task in
            Button {
              if let index = topThree.firstIndex(of: task.id) {
                topThree.remove(at: index)
              } else if topThree.count < 3 {
                topThree.append(task.id)
              }
            } label: {
              HStack(spacing: 10) {
                SerenityCheckbox(isOn: topThree.contains(task.id), size: 16)
                Text(task.title)
                  .font(SerenityType.body)
                  .foregroundStyle(SerenityPalette.textPrimary)
                  .lineLimit(1)
                Spacer()
                if let due = task.dueDate {
                  Text(SerenityDateText.due(due))
                    .font(SerenityType.caption)
                    .foregroundStyle(SerenityPalette.textSecondary)
                }
              }
              .frame(minHeight: compactLayout ? SerenityTouchMetrics.minimumTarget : nil)
              .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .hoverCursor(.pointingHand)
            .disabled(!topThree.contains(task.id) && topThree.count >= 3)
          }
        }
      }

      step(3, "One line for the journal") {
        TextField("How did today go?", text: $journalLine, axis: .vertical)
          .textFieldStyle(.plain)
          .serenityInputField()
      }
    }
  }

  /// One wide row on the Mac; on a phone the day buttons drop below the title.
  @ViewBuilder
  private func openRow(_ task: TaskEntity) -> some View {
    let title = HStack(spacing: 10) {
      Button {
        Task { await appState.toggleTaskCompletion(id: task.id) }
      } label: {
        SerenityCheckbox(isOn: task.completed)
          .frame(minHeight: compactLayout ? SerenityTouchMetrics.minimumTarget : nil)
          .contentShape(Rectangle())
      }
      .buttonStyle(.plain)
      .hoverCursor(.pointingHand)
      .accessibilityLabel("Mark \(task.title) done")
      Text(task.title)
        .font(SerenityType.body)
        .lineLimit(compactLayout ? 2 : 1)
    }
    if compactLayout {
      VStack(alignment: .leading, spacing: 0) {
        title
        TaskDayButtons(task: task, includesToday: false)
          .padding(.leading, 28)
      }
    } else {
      HStack(spacing: 10) {
        title
        Spacer(minLength: 8)
        TaskDayButtons(task: task, includesToday: false)
      }
    }
  }

  private func finish() {
    finishing = true
    let picks = topThree
    let line = journalLine
    Task {
      await appState.setTopThree(taskIDs: picks, for: tomorrow)
      await appState.completeShutdown(journalLine: line)
      finishing = false
      dismiss()
    }
  }

  private func step<Content: View>(_ number: Int, _ title: String, @ViewBuilder content: () -> Content) -> some View {
    VStack(alignment: .leading, spacing: 10) {
      Text("\(number) · \(title)")
        .font(SerenityType.bodyMedium)
        .foregroundStyle(SerenityPalette.textPrimary)
      content()
    }
  }
}

// MARK: - Focus session

/// The session under way: a live clock with pause, length changes, links, finish and discard.
private struct TodayFocusCard: View {
  @EnvironmentObject private var appState: AppState
  @State private var confirmDiscard = false
  @State private var showLink = false
  @State private var titleDraft = ""
  @FocusState private var titleFocused: Bool

  var body: some View {
    if let block = appState.activeFocusBlock {
      TimelineView(.periodic(from: .now, by: 1)) { context in
        card(block, now: context.date)
      }
      .onAppear { titleDraft = block.title == "Focus" ? "" : block.title }
      .onChange(of: block.id) { _, _ in titleDraft = block.title == "Focus" ? "" : block.title }
      .onChange(of: titleFocused) { _, focused in
        if !focused { commitTitle(block) }
      }
      .sheet(isPresented: $showLink) {
        FocusLinkSheet(blockID: block.id)
          .environmentObject(appState)
      }
    }
  }

  private func card(_ block: FocusBlockEntity, now: Date) -> some View {
    let paused = block.status == .paused
    let over = !block.isOpenEnded && FocusBlockTiming.remainingSeconds(for: block, now: now) < 0
    let todays = appState.focusBlocks(on: now)
    let position = (todays.firstIndex { $0.id == block.id } ?? 0) + 1

    return VStack(alignment: .leading, spacing: 12) {
      HStack(alignment: .firstTextBaseline) {
        Text(paused ? "FOCUS · PAUSED" : "FOCUS SESSION")
          .font(SerenityType.scaledSystem(size: 11, weight: .semibold))
          .tracking(0.9)
          .foregroundStyle(paused ? SerenityPalette.attention : SerenityPalette.textSecondary)
        Spacer()
        Text("\(position) of \(todays.count) today")
          .font(SerenityType.caption)
          .foregroundStyle(SerenityPalette.textSecondary)
      }

      HStack(alignment: .center, spacing: 12) {
        Text(FocusBlockTiming.clockText(for: block, now: now))
          .font(.system(size: SerenityType.scaledSize(44), weight: .semibold))
          .monospacedDigit()
          .foregroundStyle(over ? SerenityPalette.attention : SerenityPalette.textPrimary)
          .opacity(paused ? 0.55 : 1)
          .lineLimit(1)
          .minimumScaleFactor(0.6)
          .accessibilityLabel(FocusBlockTiming.remainingText(for: block, now: now))
        Spacer(minLength: 8)
        Button {
          Task {
            if paused {
              await appState.resumeFocusBlock(id: block.id)
            } else {
              await appState.pauseFocusBlock(id: block.id)
            }
          }
        } label: {
          Image(systemName: paused ? "play.fill" : "pause.fill")
            .font(SerenityType.scaledSystem(size: 18, weight: .bold))
            .foregroundStyle(SerenityPalette.windowBackground)
            .frame(width: 52, height: 52)
            .background(Circle().fill(SerenityPalette.textPrimary))
        }
        .buttonStyle(.plain)
        .hoverCursor(.pointingHand)
        .accessibilityLabel(paused ? "Resume focus" : "Pause focus")
      }

      if block.isOpenEnded {
        Text("No set length · counting up")
          .font(SerenityType.caption)
          .foregroundStyle(SerenityPalette.textSecondary)
      } else {
        HStack(spacing: 6) {
          Button("−5 min") {
            Task { await appState.extendFocusBlock(id: block.id, byMinutes: -5) }
          }
          .buttonStyle(SerenityPillButtonStyle(selected: false))
          .hoverCursor(.pointingHand)
          .accessibilityLabel("Five minutes shorter")
          Button("+5 min") {
            Task { await appState.extendFocusBlock(id: block.id, byMinutes: 5) }
          }
          .buttonStyle(SerenityPillButtonStyle(selected: false))
          .hoverCursor(.pointingHand)
          .accessibilityLabel("Five minutes longer")
        }
      }

      TextField("What are you focusing on?", text: $titleDraft)
        .textFieldStyle(.plain)
        .font(SerenityType.bodyLarge.weight(.medium))
        .focused($titleFocused)
        .onSubmit { commitTitle(block) }

      links(block)

      Text(loggingCaption(for: block))
        .font(SerenityType.caption)
        .foregroundStyle(SerenityPalette.textSecondary)

      HStack(spacing: 8) {
        Button("Finish") {
          commitTitle(block)
          Task { await appState.finishFocusBlock(id: block.id) }
        }
        .buttonStyle(SerenitySecondaryButtonStyle())
        .hoverCursor(.pointingHand)
        Button("Link…") {
          showLink = true
        }
        .buttonStyle(SerenitySecondaryButtonStyle())
        .hoverCursor(.pointingHand)
        Spacer()
        Button("Delete", role: .destructive) {
          if block.activeSeconds(at: Date()) < AppState.quickDeleteSeconds {
            Task { await appState.deleteFocusBlock(id: block.id) }
          } else {
            confirmDiscard = true
          }
        }
        .buttonStyle(.borderless)
        .hoverCursor(.pointingHand)
      }
    }
    .padding(18)
    .frame(maxWidth: .infinity, alignment: .leading)
    .background(RoundedRectangle(cornerRadius: 14, style: .continuous).fill(SerenityPalette.panelBackgroundRaised))
    .overlay(
      RoundedRectangle(cornerRadius: 14, style: .continuous)
        .stroke(paused ? SerenityPalette.border : SerenityPalette.accent, lineWidth: 1.5)
    )
    .confirmationDialog("Delete this focus session?", isPresented: $confirmDiscard, titleVisibility: .visible) {
      Button("Delete session", role: .destructive) {
        Task { await appState.deleteFocusBlock(id: block.id) }
      }
    } message: {
      Text(FocusEditSheet.deleteMessage(for: block))
    }
  }

  @ViewBuilder
  private func links(_ block: FocusBlockEntity) -> some View {
    if let taskId = block.taskId, let task = appState.tasks.first(where: { $0.id == taskId }) {
      HStack(spacing: 10) {
        Button {
          Task { await appState.toggleTaskCompletion(id: task.id) }
        } label: {
          SerenityCheckbox(isOn: task.completed, size: 16)
        }
        .buttonStyle(.plain)
        .hoverCursor(.pointingHand)
        .accessibilityLabel(task.completed ? "Mark \(task.title) incomplete" : "Mark \(task.title) complete")
        Text(task.title)
          .font(SerenityType.body)
          .strikethrough(task.completed, color: SerenityPalette.textSecondary)
          .lineLimit(1)
        Spacer(minLength: 4)
        unlinkButton("Unlink task") {
          Task { await appState.linkFocusBlock(id: block.id, toTask: nil) }
        }
      }
    }
    if let entryId = block.journalEntryId, let entry = appState.journalEntries.first(where: { $0.id == entryId }) {
      HStack(spacing: 10) {
        Image(systemName: "book")
          .foregroundStyle(SerenityPalette.textSecondary)
          .frame(width: 16)
          .accessibilityHidden(true)
        Text(entry.title ?? "Journal entry")
          .font(SerenityType.body)
          .lineLimit(1)
        Spacer(minLength: 4)
        unlinkButton("Unlink journal entry") {
          Task { await appState.linkFocusBlock(id: block.id, toJournalEntry: nil) }
        }
      }
    }
  }

  private func unlinkButton(_ label: String, action: @escaping () -> Void) -> some View {
    Button(action: action) {
      Image(systemName: "xmark")
        .font(SerenityType.scaledSystem(size: 10, weight: .semibold))
        .foregroundStyle(SerenityPalette.textSecondary)
        .frame(width: 22, height: 22)
    }
    .buttonStyle(.plain)
    .hoverCursor(.pointingHand)
    .accessibilityLabel(label)
  }

  private func commitTitle(_ block: FocusBlockEntity) {
    let draft = titleDraft
    Task { await appState.renameFocusBlock(id: block.id, title: draft) }
  }

  private func loggingCaption(for block: FocusBlockEntity) -> String {
    if let goalID = block.goalId, let goal = appState.goals.first(where: { $0.id == goalID }) {
      return "Logs time to \(goal.title)"
    }
    return "Logs time to every focus-time goal"
  }
}

/// Any length from 5 minutes to 4 hours, with quick picks, or no set length at all.
private struct FocusLengthPicker: View {
  @Binding var minutes: Int?
  var allowsOpenEnded = true

  @State private var text = ""

  private static let presets = [15, 25, 45, 60, 90]

  var body: some View {
    VStack(alignment: .leading, spacing: 8) {
      HStack(spacing: 6) {
        ForEach(Self.presets, id: \.self) { preset in
          Button(preset < 60 ? "\(preset)m" : (preset == 60 ? "1h" : "\(preset)m")) {
            minutes = preset
          }
          .buttonStyle(SerenityPillButtonStyle(selected: minutes == preset))
          .hoverCursor(.pointingHand)
        }
      }
      HStack(spacing: 8) {
        TextField("50", text: $text)
          .textFieldStyle(.plain)
          .serenityInputField()
          .frame(width: 80)
          .disabled(minutes == nil)
          .onChange(of: text) { _, value in
            // Kept as typed; the 5-minute to 4-hour range is applied when the session starts.
            if let number = Int(value.filter(\.isNumber)), number > 0 {
              minutes = number
            }
          }
        Text("minutes")
          .font(SerenityType.body)
          .foregroundStyle(SerenityPalette.textSecondary)
        if allowsOpenEnded {
          Spacer(minLength: 8)
          Toggle("No set length", isOn: Binding(
            get: { minutes == nil },
            set: { minutes = $0 ? nil : (Int(text) ?? 50) }
          ))
          .serenitySwitch()
          .font(SerenityType.body)
        }
      }
    }
    .onAppear { text = minutes.map(String.init) ?? "" }
    .onChange(of: minutes) { _, value in
      if let value, Int(text) != value { text = String(value) }
    }
  }
}

/// One step to start: type what it is for, or nothing, and press Return. More options holds the rest.
struct FocusStartPopover: View {
  @EnvironmentObject private var appState: AppState
  @Environment(\.dismiss) private var dismiss

  @State private var title = ""
  @State private var minutes: Int? = AppState.lastFocusMinutes
  @State private var goalID: String?
  @State private var taskID: String?
  @State private var journalEntryID: String?
  @State private var showMore = false
  @State private var planned: FocusBlockEntity?
  @FocusState private var titleFocused: Bool

  var body: some View {
    VStack(alignment: .leading, spacing: 12) {
      TextField("What are you focusing on? (optional)", text: $title)
        .textFieldStyle(.plain)
        .serenityInputField()
        .focused($titleFocused)
        .onSubmit(start)

      HStack(spacing: 8) {
        Text(lengthSummary)
          .font(SerenityType.caption)
          .foregroundStyle(SerenityPalette.textSecondary)
        Spacer()
        Button(showMore ? "Fewer options" : "More options") {
          withAnimation(.easeOut(duration: 0.15)) { showMore.toggle() }
        }
        .buttonStyle(.plain)
        .font(SerenityType.caption)
        .foregroundStyle(SerenityPalette.accent)
        .hoverCursor(.pointingHand)
        Button("Start", action: start)
          .buttonStyle(SerenityPrimaryButtonStyle())
          .hoverCursor(.pointingHand)
          .keyboardShortcut(.defaultAction)
      }

      if showMore {
        Divider()
        option("Length") {
          FocusLengthPicker(minutes: $minutes)
        }
        let goals = appState.goals.filter { $0.status == .active }
        if !goals.isEmpty {
          option("Counts toward") {
            Picker("Goal", selection: $goalID) {
              Text("Every focus-time goal").tag(String?.none)
              ForEach(goals) { goal in
                Text(goal.title).tag(Optional(goal.id))
              }
            }
            .labelsHidden()
          }
        }
        option("Working on a task") {
          Picker("Task", selection: $taskID) {
            Text("No task").tag(String?.none)
            ForEach(FocusLinkSheet.taskChoices(appState.tasks)) { task in
              Text(task.title).tag(Optional(task.id))
            }
          }
          .labelsHidden()
        }
        option("Journal entry") {
          Picker("Journal entry", selection: $journalEntryID) {
            Text("None").tag(String?.none)
            ForEach(appState.journalEntries.prefix(30)) { entry in
              Text(entry.title ?? entry.content).tag(Optional(entry.id))
            }
          }
          .labelsHidden()
        }
      }

      if let planned {
        Text("Starts the block planned for \(planned.start.formatted(date: .omitted, time: .shortened)).")
          .font(SerenityType.caption)
          .foregroundStyle(SerenityPalette.textSecondary)
      }
    }
    .padding(16)
    .frame(width: 420)
    .onAppear {
      planned = appState.plannedFocusBlockNearby()
      if let planned {
        title = planned.title == "Focus" ? "" : planned.title
        minutes = Int(planned.plannedMinutes.rounded())
        goalID = planned.goalId
        taskID = planned.taskId
        journalEntryID = planned.journalEntryId
      }
      titleFocused = true
    }
  }

  private var lengthSummary: String {
    guard let minutes else { return "No set length" }
    return "For \(TodayBriefing.durationText(minutes: Double(minutes)))"
  }

  private func option<Content: View>(_ label: String, @ViewBuilder content: () -> Content) -> some View {
    VStack(alignment: .leading, spacing: 6) {
      Text(label)
        .font(SerenityType.caption)
        .foregroundStyle(SerenityPalette.textSecondary)
      content()
    }
  }

  private func start() {
    let chosen = (title, minutes, goalID, taskID, journalEntryID)
    Task {
      await appState.startFocus(title: chosen.0, minutes: chosen.1, goalId: chosen.2, taskId: chosen.3, journalEntryId: chosen.4)
    }
    dismiss()
  }
}

/// Points a session at a task or a journal entry, during the session or any time after it.
struct FocusLinkSheet: View {
  private enum Kind: Hashable {
    case task
    case journal
  }

  @EnvironmentObject private var appState: AppState
  @Environment(\.dismiss) private var dismiss

  let blockID: String

  @State private var kind: Kind = .task
  @State private var query = ""
  @State private var writingEntry = false
  @State private var entryTitle = ""
  @State private var entryContent = ""

  /// Open tasks, the ones due soonest first.
  static func taskChoices(_ tasks: [TaskEntity]) -> [TaskEntity] {
    tasks
      .filter { !$0.completed }
      .sorted { ($0.dueDate ?? .distantFuture, $0.createdAt) < ($1.dueDate ?? .distantFuture, $1.createdAt) }
  }

  private var block: FocusBlockEntity? {
    appState.focusBlocks.first { $0.id == blockID }
  }

  var body: some View {
    VStack(alignment: .leading, spacing: 14) {
      HStack {
        Text("Link this session")
          .font(SerenityType.sectionTitle)
        Spacer()
        Button("Done") { dismiss() }
          .buttonStyle(SerenityPrimaryButtonStyle())
          .hoverCursor(.pointingHand)
          .keyboardShortcut(.defaultAction)
      }

      Picker("Link to", selection: $kind) {
        Text("Task").tag(Kind.task)
        Text("Journal entry").tag(Kind.journal)
      }
      .labelsHidden()
      .pickerStyle(.segmented)

      if writingEntry {
        newEntryForm
      } else {
        TextField(kind == .task ? "Search open tasks" : "Search journal entries", text: $query)
          .textFieldStyle(.plain)
          .serenityInputField()

        if kind == .journal {
          Button {
            entryTitle = block.map { $0.title == "Focus" ? "" : $0.title } ?? ""
            writingEntry = true
          } label: {
            Label("New entry from this session", systemImage: "square.and.pencil")
          }
          .buttonStyle(SerenitySecondaryButtonStyle())
          .hoverCursor(.pointingHand)
        }

        ScrollView {
          VStack(alignment: .leading, spacing: 4) {
            switch kind {
            case .task:
              ForEach(matchingTasks.prefix(40)) { task in
                choiceRow(task.title, detail: task.dueDate.map { SerenityDateText.due($0) }, selected: block?.taskId == task.id) {
                  Task { await appState.linkFocusBlock(id: blockID, toTask: block?.taskId == task.id ? nil : task.id) }
                }
              }
            case .journal:
              ForEach(matchingEntries.prefix(40)) { entry in
                choiceRow(entry.title ?? entry.content, detail: entry.date.formatted(date: .abbreviated, time: .omitted), selected: block?.journalEntryId == entry.id) {
                  Task { await appState.linkFocusBlock(id: blockID, toJournalEntry: block?.journalEntryId == entry.id ? nil : entry.id) }
                }
              }
            }
          }
        }
        .frame(minHeight: 220, maxHeight: 360)
      }
    }
    .padding(20)
    .frame(minWidth: 480)
  }

  private var matchingTasks: [TaskEntity] {
    let choices = Self.taskChoices(appState.tasks)
    let trimmed = query.trimmingCharacters(in: .whitespaces).lowercased()
    return trimmed.isEmpty ? choices : choices.filter { $0.title.lowercased().contains(trimmed) }
  }

  private var matchingEntries: [JournalEntryEntity] {
    let trimmed = query.trimmingCharacters(in: .whitespaces).lowercased()
    guard !trimmed.isEmpty else { return appState.journalEntries }
    return appState.journalEntries.filter { "\($0.title ?? "") \($0.content)".lowercased().contains(trimmed) }
  }

  private func choiceRow(_ title: String, detail: String?, selected: Bool, action: @escaping () -> Void) -> some View {
    Button(action: action) {
      HStack(spacing: 10) {
        Image(systemName: selected ? "checkmark.circle.fill" : "circle")
          .foregroundStyle(selected ? SerenityPalette.accent : SerenityPalette.textSecondary)
        Text(title)
          .font(SerenityType.body)
          .foregroundStyle(SerenityPalette.textPrimary)
          .lineLimit(1)
        Spacer(minLength: 8)
        if let detail {
          Text(detail)
            .font(SerenityType.caption)
            .foregroundStyle(SerenityPalette.textSecondary)
        }
      }
      .padding(.horizontal, 10)
      .padding(.vertical, 8)
      .background(RoundedRectangle(cornerRadius: 8, style: .continuous).fill(selected ? SerenityPalette.activeItemBackground : .clear))
      .contentShape(Rectangle())
    }
    .buttonStyle(.plain)
    .hoverCursor(.pointingHand)
    .accessibilityAddTraits(selected ? .isSelected : [])
  }

  private var newEntryForm: some View {
    VStack(alignment: .leading, spacing: 10) {
      TextField("Title (leave blank and one is written for you)", text: $entryTitle)
        .textFieldStyle(.plain)
        .serenityInputField()
      TextEditor(text: $entryContent)
        .font(SerenityType.body)
        .scrollContentBackground(.hidden)
        .serenityTextArea(minHeight: 140)
      HStack {
        Spacer()
        Button("Back") { writingEntry = false }
          .buttonStyle(SerenitySecondaryButtonStyle())
          .hoverCursor(.pointingHand)
        Button("Save and link") {
          let title = entryTitle
          let content = entryContent
          Task {
            if await appState.createJournalEntryForFocusBlock(id: blockID, title: title, content: content) {
              writingEntry = false
              entryContent = ""
            }
          }
        }
        .buttonStyle(SerenityPrimaryButtonStyle())
        .hoverCursor(.pointingHand)
        .disabled(entryContent.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
      }
    }
  }
}

/// Rename, retime, correct or delete any focus session, planned, running or finished.
struct FocusEditSheet: View {
  @EnvironmentObject private var appState: AppState
  @Environment(\.dismiss) private var dismiss

  let blockID: String

  @State private var edit: AppState.FocusBlockEdit?
  @State private var showLinks = false
  @State private var confirmDelete = false

  static func deleteMessage(for block: FocusBlockEntity) -> String {
    switch block.status {
    case .planned:
      return "The planned block is removed from today's plan."
    case .running, .paused:
      return "The session stops and none of its time is logged."
    case .done:
      var message = "Its \(TodayBriefing.durationText(minutes: block.loggedMinutes)) will no longer count toward your goals"
      message += block.taskId == nil ? "." : ", and the linked task loses its line for it."
      return message
    }
  }

  private var block: FocusBlockEntity? {
    appState.focusBlocks.first { $0.id == blockID }
  }

  var body: some View {
    VStack(alignment: .leading, spacing: 16) {
      if let block, edit != nil {
        form(block)
      } else {
        Text("This session no longer exists.")
          .font(SerenityType.body)
          .foregroundStyle(SerenityPalette.textSecondary)
        HStack {
          Spacer()
          Button("Close") { dismiss() }
            .buttonStyle(SerenitySecondaryButtonStyle())
        }
      }
    }
    .padding(20)
    .frame(minWidth: 460)
    .onAppear {
      if edit == nil, let block { edit = AppState.FocusBlockEdit(block: block) }
    }
    .sheet(isPresented: $showLinks) {
      FocusLinkSheet(blockID: blockID)
        .environmentObject(appState)
    }
  }

  @ViewBuilder
  private func form(_ block: FocusBlockEntity) -> some View {
    Text(heading(for: block))
      .font(SerenityType.sectionTitle)

    field("Title") {
      TextField("What it was for (blank reads as Focus)", text: binding(\.title))
        .textFieldStyle(.plain)
        .serenityInputField()
    }

    switch block.status {
    case .planned:
      field("Starts") {
        DatePicker("Starts", selection: binding(\.start), displayedComponents: [.date, .hourAndMinute])
          .labelsHidden()
      }
      field("Length") {
        FocusLengthPicker(
          minutes: Binding(get: { edit?.minutes }, set: { edit?.minutes = $0 ?? edit?.minutes ?? 50 }),
          allowsOpenEnded: false
        )
      }
    case .done:
      field("Minutes logged") {
        HStack(spacing: 8) {
          TextField("45", value: binding(\.loggedMinutes), format: .number)
            .textFieldStyle(.plain)
            .serenityInputField()
            .frame(width: 90)
          Text("Fix this if the timer ran on after you stopped working.")
            .font(SerenityType.caption)
            .foregroundStyle(SerenityPalette.textSecondary)
        }
      }
    case .running, .paused:
      Text("Change the length from the focus card while it runs.")
        .font(SerenityType.caption)
        .foregroundStyle(SerenityPalette.textSecondary)
    }

    let goals = appState.goals.filter { $0.status == .active }
    if !goals.isEmpty {
      field("Counts toward") {
        Picker("Goal", selection: binding(\.goalId)) {
          Text("Every focus-time goal").tag(String?.none)
          ForEach(goals) { goal in
            Text(goal.title).tag(Optional(goal.id))
          }
        }
        .labelsHidden()
      }
    }

    field("Linked to") {
      HStack(spacing: 10) {
        Text(appState.focusLinkSummary(for: block) ?? "Nothing yet")
          .font(SerenityType.body)
          .foregroundStyle(SerenityPalette.textSecondary)
          .lineLimit(1)
        Spacer()
        Button("Change links…") { showLinks = true }
          .buttonStyle(SerenitySecondaryButtonStyle())
          .hoverCursor(.pointingHand)
      }
    }

    HStack {
      Button("Delete session…", role: .destructive) {
        confirmDelete = true
      }
      .buttonStyle(.borderless)
      .hoverCursor(.pointingHand)
      Spacer()
      Button("Cancel") { dismiss() }
        .buttonStyle(SerenitySecondaryButtonStyle())
        .hoverCursor(.pointingHand)
      Button("Save") {
        if let edit {
          Task { await appState.editFocusBlock(id: blockID, edit) }
        }
        dismiss()
      }
      .buttonStyle(SerenityPrimaryButtonStyle())
      .hoverCursor(.pointingHand)
      .keyboardShortcut(.defaultAction)
    }
    .confirmationDialog("Delete this focus session?", isPresented: $confirmDelete, titleVisibility: .visible) {
      Button("Delete session", role: .destructive) {
        Task { await appState.deleteFocusBlock(id: blockID) }
        dismiss()
      }
    } message: {
      Text(Self.deleteMessage(for: block))
    }
  }

  private func heading(for block: FocusBlockEntity) -> String {
    switch block.status {
    case .planned:
      return "Edit planned focus"
    case .running, .paused:
      return "Edit focus session"
    case .done:
      return "Edit finished session"
    }
  }

  private func binding<Value>(_ keyPath: WritableKeyPath<AppState.FocusBlockEdit, Value>) -> Binding<Value> {
    Binding(
      get: { edit![keyPath: keyPath] },
      set: { edit?[keyPath: keyPath] = $0 }
    )
  }

  private func field<Content: View>(_ label: String, @ViewBuilder content: () -> Content) -> some View {
    VStack(alignment: .leading, spacing: 7) {
      Text(label)
        .font(SerenityType.caption)
        .foregroundStyle(SerenityPalette.textSecondary)
      content()
    }
  }
}

/// The bar that takes a deletion back. Inverted against the page so it stands out in every theme,
/// with a line that drains as its time runs out.
private struct UndoToastBanner: View {
  let toast: AppState.UndoToast
  let onUndo: () -> Void
  let onDismiss: () -> Void

  @State private var remaining: CGFloat = 1

  var body: some View {
    HStack(spacing: 14) {
      Image(systemName: "trash")
        .font(SerenityType.scaledSystem(size: 15, weight: .semibold))
        .foregroundStyle(SerenityPalette.windowBackground.opacity(0.75))
        .accessibilityHidden(true)

      Text(toast.message)
        .font(SerenityType.bodyLarge.weight(.semibold))
        .foregroundStyle(SerenityPalette.windowBackground)

      Button(action: onUndo) {
        Text("Undo")
          .font(SerenityType.bodyLarge.weight(.bold))
          .foregroundStyle(SerenityPalette.textPrimary)
          .padding(.horizontal, 16)
          .padding(.vertical, 7)
          .background(Capsule().fill(SerenityPalette.windowBackground))
          .contentShape(Capsule())
      }
      .buttonStyle(.plain)
      .hoverCursor(.pointingHand)
      .accessibilityHint("Brings the session back")

      Button(action: onDismiss) {
        Image(systemName: "xmark")
          .font(SerenityType.scaledSystem(size: 11, weight: .bold))
          .foregroundStyle(SerenityPalette.windowBackground.opacity(0.75))
          .frame(width: 24, height: 24)
          .contentShape(Rectangle())
      }
      .buttonStyle(.plain)
      .hoverCursor(.pointingHand)
      .accessibilityLabel("Dismiss")
    }
    .padding(.leading, 20)
    .padding(.trailing, 12)
    .padding(.vertical, 12)
    .background(Capsule().fill(SerenityPalette.textPrimary))
    .overlay(alignment: .bottom) {
      GeometryReader { proxy in
        Capsule()
          .fill(SerenityPalette.windowBackground.opacity(0.45))
          .frame(width: proxy.size.width * remaining, height: 3)
          .frame(maxWidth: .infinity, alignment: .leading)
      }
      .frame(height: 3)
      .padding(.horizontal, 22)
      .padding(.bottom, 4)
      .accessibilityHidden(true)
    }
    .shadow(color: Color.black.opacity(0.35), radius: 20, y: 8)
    .onAppear {
      withAnimation(.linear(duration: AppState.undoToastSeconds)) {
        remaining = 0
      }
      AccessibilityNotification.Announcement("\(toast.message). Undo available.").post()
    }
  }
}

#if os(macOS)
private struct ClaudeBridgeSettingsContent: View {
  @ObservedObject var settings: ClaudeBridgeSettings
  let status: ClaudeBridgeController.Status
  let socketPath: String?

  @State private var state: ClaudeDesktopInstaller.State = .notAdded
  @State private var confirmingAdd = false
  @State private var confirmingRemove = false
  @State private var justChanged = false
  @State private var errorMessage: String?
  @State private var copied = false
  @State private var restarting = false
  @State private var showingDetails = false
  private let installer = ClaudeDesktopInstaller.live

  private var configPath: String {
    (installer.configURL.path as NSString).abbreviatingWithTildeInPath
  }

  var body: some View {
    VStack(alignment: .leading, spacing: 22) {
      header

      if case let .failed(message) = status {
        HStack(alignment: .top, spacing: 9) {
          Image(systemName: "exclamationmark.triangle.fill")
            .foregroundStyle(SerenityPalette.attention)
          Text(message)
            .font(SerenityType.scaledSystem(size: 13))
            .foregroundStyle(SerenityPalette.textSecondary)
            .fixedSize(horizontal: false, vertical: true)
          Spacer(minLength: 0)
        }
        .padding(12)
        .background(SerenityPalette.attention.opacity(0.10), in: RoundedRectangle(cornerRadius: 10, style: .continuous))
      }

      group("What Claude can see") {
        settingRow("Tasks, goals, routines and focus", detail: "Always shared while connected.") {
          Text("Always")
            .font(SerenityType.scaledSystem(size: 13))
            .foregroundStyle(SerenityPalette.textSecondary)
        }
        rowDivider
        settingRow("Journal entries", detail: "Let Claude read and write your journal. Off by default.") {
          Toggle("Let Claude read and write journal entries", isOn: $settings.journalAccess)
            .labelsHidden()
            .serenitySwitch()
            .disabled(!settings.isEnabled)
        }
      }

      group("Claude apps") {
        desktopRow
        if state != .helperMissing {
          rowDivider
          codeRow
        }
      }

      changesSection

      DisclosureGroup(isExpanded: $showingDetails) {
        VStack(alignment: .leading, spacing: 12) {
          if let socketPath {
            detailLine("Connection", socketPath)
          }
          if case let .pointsElsewhere(path) = state {
            detailLine("Claude Desktop starts", (path as NSString).abbreviatingWithTildeInPath)
          }
          detailLine("Claude Desktop settings file", configPath)
        }
        .padding(.top, 12)
        .frame(maxWidth: .infinity, alignment: .leading)
      } label: {
        Text("Details for troubleshooting")
          .font(SerenityType.scaledSystem(size: 13, weight: .semibold))
          .foregroundStyle(SerenityPalette.textSecondary)
          .frame(maxWidth: .infinity, alignment: .leading)
          .contentShape(Rectangle())
          .onTapGesture { withAnimation(.easeOut(duration: 0.15)) { showingDetails.toggle() } }
      }
      .padding(.horizontal, 18)
      .padding(.vertical, 14)
      .modifier(ClaudeCardStyle())
    }
    .onAppear(perform: refresh)
    .alert("Add Serenity to Claude Desktop?", isPresented: $confirmingAdd) {
      Button("Add") { change(installer.install) }
      Button("Cancel", role: .cancel) {}
    } message: {
      Text("This goes into Claude Desktop's settings file, \(configPath):\n\n\(installer.entrySnippet)\n\nYour other settings stay as they are, and a copy of the file is saved beside it first.\(settings.isEnabled ? "" : " Connect to Claude will be turned on.")")
    }
    .alert("Remove Serenity from Claude Desktop?", isPresented: $confirmingRemove) {
      Button("Remove", role: .destructive) { change(installer.remove) }
      Button("Cancel", role: .cancel) {}
    } message: {
      Text("Claude Desktop will stop seeing Serenity after it restarts. Nothing in Serenity is deleted.")
    }
  }

  // MARK: Header

  private var header: some View {
    let tint = status == .listening ? SerenityPalette.routineAccent : SerenityPalette.textSecondary
    return HStack(alignment: .center, spacing: 16) {
      Image(systemName: "sparkles")
        .font(SerenityType.scaledSystem(size: 20, weight: .semibold))
        .foregroundStyle(tint)
        .frame(width: 48, height: 48)
        .background(tint.opacity(0.14), in: RoundedRectangle(cornerRadius: 13, style: .continuous))
        .accessibilityHidden(true)
      VStack(alignment: .leading, spacing: 4) {
        HStack(spacing: 10) {
          Text("Connect to Claude")
            .font(SerenityType.sectionTitle)
          headerPill
        }
        Text("Claude Desktop and Claude Code can read your day and make changes through Serenity. Only apps running as you on this Mac can connect.")
          .font(SerenityType.scaledSystem(size: 13))
          .foregroundStyle(SerenityPalette.textSecondary)
          .fixedSize(horizontal: false, vertical: true)
      }
      Spacer(minLength: 12)
      Toggle("Connect to Claude", isOn: $settings.isEnabled)
        .labelsHidden()
        .serenitySwitch()
    }
    .padding(.horizontal, 22)
    .padding(.vertical, 20)
    .modifier(ClaudeCardStyle())
  }

  @ViewBuilder
  private var headerPill: some View {
    switch status {
    case .listening:
      ClaudeStatusPill(text: "On", tint: SerenityPalette.routineAccent, dot: true)
    case .off:
      ClaudeStatusPill(text: "Off", tint: SerenityPalette.textSecondary, dot: true)
    case .failed:
      ClaudeStatusPill(text: "Couldn't start", tint: SerenityPalette.attention, dot: true)
    }
  }

  // MARK: Apps

  private var desktopRow: some View {
    VStack(alignment: .leading, spacing: 8) {
      ViewThatFits(in: .horizontal) {
        HStack(alignment: .center, spacing: 16) {
          desktopSummary
          Spacer(minLength: 12)
          desktopAction
        }
        VStack(alignment: .leading, spacing: 12) {
          desktopSummary
          desktopAction.padding(.leading, 52)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
      }
      if let errorMessage {
        Text(errorMessage)
          .font(SerenityType.scaledSystem(size: 12))
          .foregroundStyle(SerenityPalette.attention)
          .fixedSize(horizontal: false, vertical: true)
          .padding(.leading, 52)
      }
    }
    .padding(18)
  }

  private var desktopSummary: some View {
    let pill = desktopPill
    return HStack(alignment: .top, spacing: 16) {
      appIcon("desktopcomputer")
      VStack(alignment: .leading, spacing: 4) {
        HStack(spacing: 10) {
          Text("Claude Desktop")
            .font(SerenityType.body.weight(.semibold))
          ClaudeStatusPill(text: pill.text, tint: pill.tint, dot: false)
        }
        Text(desktopText)
          .font(SerenityType.scaledSystem(size: 13))
          .foregroundStyle(SerenityPalette.textSecondary)
          .fixedSize(horizontal: false, vertical: true)
      }
    }
  }

  private var desktopPill: (text: String, tint: Color) {
    switch state {
    case .helperMissing: return ("Not in this build", SerenityPalette.textSecondary)
    case .claudeNotFound: return ("Not installed", SerenityPalette.textSecondary)
    case .notAdded: return ("Not added", SerenityPalette.textSecondary)
    case .added: return (justChanged ? "Added, needs a restart" : "Added", SerenityPalette.routineAccent)
    case .pointsElsewhere: return ("Linked to another copy", SerenityPalette.attention)
    }
  }

  private var desktopText: String {
    switch state {
    case .helperMissing:
      return "This build doesn't include the connector. Use Serenity built from Xcode or the installed app."
    case .claudeNotFound:
      return "Install Claude Desktop to ask about your day and see the Today card in the chat."
    case .notAdded:
      return "Adds Serenity to Claude Desktop, so you can ask about your day and see the Today card in the chat."
    case .added:
      return justChanged
        ? "Restart Claude Desktop to load it, then ask “What's on today in Serenity?”"
        : "Ask Claude “What's on today in Serenity?”"
    case let .pointsElsewhere(path):
      let other = path.contains("/DerivedData/") ? "a test build of Serenity from Xcode" : "another copy of Serenity"
      return "It's set to \(other). Switch it so Claude talks to this app."
    }
  }

  @ViewBuilder
  private var desktopAction: some View {
    switch state {
    case .helperMissing:
      EmptyView()
    case .claudeNotFound:
      Button("Get Claude Desktop") {
        if let url = URL(string: "https://claude.ai/download") { NSWorkspace.shared.open(url) }
      }
      .buttonStyle(SerenitySecondaryButtonStyle())
      .hoverCursor(.pointingHand)
    case .notAdded:
      Button("Add to Claude Desktop") { confirmingAdd = true }
        .buttonStyle(SerenityPrimaryButtonStyle())
        .hoverCursor(.pointingHand)
    case .pointsElsewhere:
      Button("Switch to this copy") { confirmingAdd = true }
        .buttonStyle(SerenityPrimaryButtonStyle())
        .hoverCursor(.pointingHand)
    case .added:
      if justChanged || !ClaudeDesktopInstaller.isClaudeRunning {
        Button(ClaudeDesktopInstaller.isClaudeRunning ? "Restart Claude Desktop" : "Open Claude Desktop") {
          restarting = true
          Task {
            await ClaudeDesktopInstaller.restartClaude()
            restarting = false
            justChanged = false
          }
        }
        .buttonStyle(SerenityPrimaryButtonStyle())
        .hoverCursor(.pointingHand)
        .disabled(restarting)
      } else {
        Button("Remove") { confirmingRemove = true }
          .buttonStyle(SerenitySecondaryButtonStyle())
          .hoverCursor(.pointingHand)
      }
    }
  }

  private var codeRow: some View {
    VStack(alignment: .leading, spacing: 12) {
      HStack(alignment: .top, spacing: 16) {
        appIcon("terminal")
        VStack(alignment: .leading, spacing: 4) {
          Text("Claude Code")
            .font(SerenityType.body.weight(.semibold))
          Text("Run this once in Terminal. Answers come back as text, without the Today card.")
            .font(SerenityType.scaledSystem(size: 13))
            .foregroundStyle(SerenityPalette.textSecondary)
            .fixedSize(horizontal: false, vertical: true)
        }
      }
      HStack(spacing: 10) {
        ScrollView(.horizontal, showsIndicators: false) {
          Text(installer.claudeCodeCommand)
            .font(.system(size: SerenityType.scaledSize(12.5), design: .monospaced))
            .foregroundStyle(SerenityPalette.textPrimary)
            .lineLimit(1)
            .textSelection(.enabled)
        }
        Button {
          NSPasteboard.general.clearContents()
          NSPasteboard.general.setString(installer.claudeCodeCommand, forType: .string)
          copied = true
        } label: {
          Label(copied ? "Copied" : "Copy", systemImage: copied ? "checkmark" : "doc.on.doc")
            .font(SerenityType.scaledSystem(size: 12, weight: .semibold))
            .foregroundStyle(SerenityPalette.textPrimary)
            .padding(.horizontal, 12)
            .frame(height: 30)
            .background(SerenityPalette.panelBackgroundRaised, in: RoundedRectangle(cornerRadius: 8, style: .continuous))
            .overlay(RoundedRectangle(cornerRadius: 8, style: .continuous).stroke(SerenityPalette.border, lineWidth: 1))
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .hoverCursor(.pointingHand)
        .accessibilityLabel(copied ? "Copied" : "Copy command")
      }
      .padding(.leading, 14)
      .padding(.trailing, 10)
      .padding(.vertical, 10)
      .background(SerenityPalette.windowBackground, in: RoundedRectangle(cornerRadius: 10, style: .continuous))
      .overlay(RoundedRectangle(cornerRadius: 10, style: .continuous).stroke(SerenityPalette.thinBorder, lineWidth: 1))
      .padding(.leading, 52)
    }
    .padding(18)
  }

  // MARK: Changes

  private var changesSection: some View {
    VStack(alignment: .leading, spacing: 10) {
      HStack {
        Text("Changes made by Claude")
          .font(SerenityType.scaledSystem(size: 13, weight: .semibold))
          .foregroundStyle(SerenityPalette.textSecondary)
        Spacer()
        if !settings.activity.isEmpty {
          Button("Clear") { settings.clearActivity() }
            .buttonStyle(.plain)
            .font(SerenityType.scaledSystem(size: 13, weight: .medium))
            .foregroundStyle(SerenityPalette.accent)
            .hoverCursor(.pointingHand)
        }
      }
      .padding(.horizontal, 2)
      VStack(spacing: 0) {
        if settings.activity.isEmpty {
          Text("Nothing yet. Changes Claude makes in Serenity show up here.")
            .font(SerenityType.scaledSystem(size: 13))
            .foregroundStyle(SerenityPalette.textSecondary)
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(.horizontal, 18)
            .padding(.vertical, 14)
        } else {
          let entries = Array(settings.activity.prefix(12))
          ForEach(Array(entries.enumerated()), id: \.element.id) { index, entry in
            if index > 0 { rowDivider }
            HStack(spacing: 12) {
              Image(systemName: Self.symbol(for: entry.summary))
                .font(SerenityType.scaledSystem(size: 11, weight: .bold))
                .foregroundStyle(SerenityPalette.accent)
                .frame(width: 26, height: 26)
                .background(SerenityPalette.panelBackgroundRaised, in: RoundedRectangle(cornerRadius: 8, style: .continuous))
                .accessibilityHidden(true)
              Text(entry.summary)
                .font(SerenityType.bodyMedium.weight(.regular))
                .foregroundStyle(SerenityPalette.textPrimary)
                .lineLimit(1)
                .truncationMode(.tail)
              Spacer(minLength: 8)
              Text(Self.relative(entry.date))
                .font(SerenityType.scaledSystem(size: 12))
                .foregroundStyle(SerenityPalette.textSecondary)
                .lineLimit(1)
            }
            .padding(.horizontal, 18)
            .padding(.vertical, 12)
          }
        }
      }
      .modifier(ClaudeCardStyle())
    }
  }

  static func symbol(for summary: String) -> String {
    let lower = summary.lowercased()
    if lower.hasPrefix("added") { return "plus" }
    if lower.hasPrefix("completed") || lower.hasPrefix("ticked") { return "checkmark" }
    if lower.hasPrefix("reopened") || lower.hasPrefix("unticked") { return "arrow.uturn.backward" }
    if lower.contains("focus") || lower.contains(" min on ") { return "timer" }
    if lower.hasPrefix("moved") { return "calendar" }
    if lower.hasPrefix("linked") { return "link" }
    if lower.hasPrefix("checked in") { return "target" }
    if lower.hasPrefix("wrote journal") { return "book" }
    return "circle.fill"
  }

  static func relative(_ date: Date, now: Date = Date()) -> String {
    if now.timeIntervalSince(date) < 60 { return "Just now" }
    let formatter = RelativeDateTimeFormatter()
    formatter.unitsStyle = .full
    return formatter.localizedString(for: date, relativeTo: now)
  }

  // MARK: Building blocks

  private func group<Content: View>(_ title: String, @ViewBuilder content: () -> Content) -> some View {
    VStack(alignment: .leading, spacing: 10) {
      Text(title)
        .font(SerenityType.scaledSystem(size: 13, weight: .semibold))
        .foregroundStyle(SerenityPalette.textSecondary)
        .padding(.horizontal, 2)
      VStack(spacing: 0) { content() }
        .modifier(ClaudeCardStyle())
    }
  }

  private func settingRow<Trailing: View>(_ title: String, detail: String, @ViewBuilder trailing: () -> Trailing) -> some View {
    HStack(spacing: 16) {
      VStack(alignment: .leading, spacing: 3) {
        Text(title)
          .font(SerenityType.body.weight(.medium))
        Text(detail)
          .font(SerenityType.scaledSystem(size: 13))
          .foregroundStyle(SerenityPalette.textSecondary)
          .fixedSize(horizontal: false, vertical: true)
      }
      Spacer(minLength: 12)
      trailing()
    }
    .padding(.horizontal, 18)
    .padding(.vertical, 16)
  }

  private var rowDivider: some View {
    Divider().overlay(SerenityPalette.thinBorder)
  }

  private func appIcon(_ systemName: String) -> some View {
    Image(systemName: systemName)
      .font(SerenityType.scaledSystem(size: 15, weight: .medium))
      .foregroundStyle(SerenityPalette.textPrimary)
      .frame(width: 36, height: 36)
      .background(SerenityPalette.panelBackgroundRaised, in: RoundedRectangle(cornerRadius: 10, style: .continuous))
      .accessibilityHidden(true)
  }

  private func detailLine(_ label: String, _ value: String) -> some View {
    VStack(alignment: .leading, spacing: 4) {
      Text(label)
        .font(SerenityType.scaledSystem(size: 12))
        .foregroundStyle(SerenityPalette.textSecondary)
      Text(value)
        .font(.system(size: SerenityType.scaledSize(12), design: .monospaced))
        .foregroundStyle(SerenityPalette.textPrimary)
        .textSelection(.enabled)
        .fixedSize(horizontal: false, vertical: true)
    }
  }

  private func refresh() {
    state = installer.state()
  }

  private func change(_ action: () throws -> Void) {
    do {
      try action()
      errorMessage = nil
      justChanged = true
      if !settings.isEnabled, installer.state() == .added { settings.isEnabled = true }
    } catch {
      errorMessage = error.localizedDescription
    }
    refresh()
  }
}

private struct ClaudeStatusPill: View {
  let text: String
  let tint: Color
  let dot: Bool

  var body: some View {
    HStack(spacing: 6) {
      if dot {
        Circle().fill(tint).frame(width: 6, height: 6)
      }
      Text(text)
    }
    .font(SerenityType.scaledSystem(size: 12, weight: .semibold))
    .foregroundStyle(tint)
    .padding(.horizontal, 8)
    .padding(.vertical, 3)
    .background(tint.opacity(0.14), in: Capsule())
    .fixedSize()
  }
}

private struct ClaudeCardStyle: ViewModifier {
  func body(content: Content) -> some View {
    content
      .frame(maxWidth: .infinity, alignment: .leading)
      .background(SerenityPalette.panelBackground, in: RoundedRectangle(cornerRadius: 14, style: .continuous))
      .overlay(RoundedRectangle(cornerRadius: 14, style: .continuous).stroke(SerenityPalette.thinBorder, lineWidth: 1))
  }
}
#endif
