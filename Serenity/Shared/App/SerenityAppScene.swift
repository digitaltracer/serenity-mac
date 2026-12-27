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
    .alert(item: $appState.activeAlert) { alert in
      Alert(title: Text(alert.title), message: Text(alert.message), dismissButton: .default(Text("OK")))
    }
    // The Mac and iPad draw find over their own window.
    .sheet(isPresented: Binding(get: { isCompactLayout && appState.isGlobalSearchPresented }, set: { appState.isGlobalSearchPresented = $0 }), onDismiss: {
      appState.closeGlobalSearch()
    }) {
      GlobalSearchSheet()
        .environmentObject(appState)
        .environment(\.serenityCompactLayout, isCompactLayout)
    }
    .sheet(isPresented: $appState.isInboxTriagePresented) {
      InboxTriageSheet()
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
      DeskFrame()
    }
#else
    DeskFrame()
#endif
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

private extension AppSection {
  var subtitle: String {
    switch self {
    case .home:
      return "Your day at a glance"
    case .actionHub:
      return "Task and project control center"
    case .plan:
      return "The week ahead"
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
              case .home, .plan, .journal, .standup, .review, .integrations, .settings:
                EmptyView()
              case .actionHub:
                ActionHubSectionView(onEditTask: openTaskEditor)
              case .goals:
                GoalsSectionView()
              case .routines:
                RoutinesSectionView(gymRoutineID: $gymRoutineID)
              case .projects:
                ProjectsSectionView()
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
        sectionHeader(density: density)

        TopBarButton(symbol: "magnifyingglass", accessibilityLabel: "Search") {
          appState.openGlobalSearch()
        }
      }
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
      Text(section.title)
        .font(density.sectionTitleFont)

      Spacer()
    }
    .padding(.vertical, 4)
  }
}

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
  private static let quickCapturePreviewDateFormatter: DateFormatter = {
    let formatter = DateFormatter()
    formatter.dateStyle = .medium
    formatter.timeStyle = .short
    return formatter
  }()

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
      metadata.append(Self.quickCapturePreviewDateFormatter.string(from: dueDate))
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

struct GitHubFlavoredMarkdownView: View {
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

enum ProjectColorCodec {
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

#if os(macOS)
#endif
