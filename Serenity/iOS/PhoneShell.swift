#if os(iOS)
import SwiftUI
import UIKit

/// The designer's haptic map: light on tick, success on save, rigid/soft around hold-to-talk,
/// selection on steppers, warning on focus end or a streak reset, nothing on scroll.
enum PhoneHaptics {
  static func tick() { UIImpactFeedbackGenerator(style: .light).impactOccurred() }
  static func success() { UINotificationFeedbackGenerator().notificationOccurred(.success) }
  static func holdStart() { UIImpactFeedbackGenerator(style: .rigid).impactOccurred() }
  static func holdRelease() { UIImpactFeedbackGenerator(style: .soft).impactOccurred() }
  static func selection() { UISelectionFeedbackGenerator().selectionChanged() }
  static func warning() { UINotificationFeedbackGenerator().notificationOccurred(.warning) }
}

enum PhoneTabBarMetrics {
  static let height: CGFloat = 62
  static let captureDiameter: CGFloat = 48
  /// Room each tab keeps clear under its content so the floating bar never covers the last row.
  static let reserved: CGFloat = height + 18
}

private enum PhoneMoreAction: Equatable {
  case section(AppSection)
  case search
  case help
}

struct SerenityPhoneTabShell: View {
  @EnvironmentObject private var appState: AppState
  @StateObject private var capture = PhoneCaptureModel()
  @State private var pendingMoreAction: PhoneMoreAction?

  var body: some View {
    ZStack(alignment: .bottom) {
      TabView(selection: tabSelection) {
        ForEach(SerenityPhoneTab.allCases) { tab in
          tabStack(tab)
            .tag(tab)
        }
      }

      PhoneTabBar(
        selected: SerenityPhoneTab.containing(appState.selectedSection),
        onSelect: { appState.setSection($0.rootSection) },
        capture: capture
      )
      .padding(.horizontal, 14)
      .padding(.bottom, 2)
      .ignoresSafeArea(.keyboard, edges: .bottom)
      // Above the capture sheet's dimming while the bar itself is the recorder.
      .zIndex(capture.isRecordingFromBar ? 2 : 0)

      if !capture.isHidden {
        PhoneCaptureOverlay(model: capture)
          .transition(.move(edge: .bottom).combined(with: .opacity))
          .zIndex(1)
      }
    }
    .animation(.spring(response: 0.34, dampingFraction: 0.9), value: capture.isHidden)
    .onAppear { capture.appState = appState }
    .fullScreenCover(isPresented: $appState.isPhoneFocusPresented) {
      PhoneFocusScreen()
        .environmentObject(appState)
    }
    .onChange(of: appState.phoneDeepLink) { _, url in
      guard let url else { return }
      appState.phoneDeepLink = nil
      open(PhoneDeepLink(url))
    }
    .sheet(isPresented: $appState.isPhoneMorePresented, onDismiss: runPendingMoreAction) {
      PhoneMoreSheet { action in
        pendingMoreAction = action
        appState.isPhoneMorePresented = false
      }
      .environmentObject(appState)
    }
  }

  private var tabSelection: Binding<SerenityPhoneTab> {
    Binding(
      get: { SerenityPhoneTab.containing(appState.selectedSection) },
      // Choosing the tab you are on clears its push, like the system tab bar.
      set: { appState.setSection($0.rootSection) }
    )
  }

  private func tabStack(_ tab: SerenityPhoneTab) -> some View {
    NavigationStack {
      PhoneTabRoot(tab: tab)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background { SerenityDetailBackground() }
        .toolbar(.hidden, for: .navigationBar)
        .toolbar(.hidden, for: .tabBar)
        .safeAreaInset(edge: .bottom, spacing: 0) { Color.clear.frame(height: PhoneTabBarMetrics.reserved) }
        .navigationDestination(isPresented: pushBinding(tab)) {
          Group {
            if let pushed = SerenityPhoneTab.pushedSection(for: tab, selected: appState.selectedSection) {
              if pushed == .routines {
                PhoneRoutinesView()
              } else {
                SectionView(section: pushed, showsPageHeader: false)
                  .navigationTitle(pushed.title)
              }
            }
          }
          .frame(maxWidth: .infinity, maxHeight: .infinity)
          .background { SerenityDetailBackground() }
          .navigationBarTitleDisplayMode(.inline)
          .toolbar(.hidden, for: .tabBar)
          .safeAreaInset(edge: .bottom, spacing: 0) { Color.clear.frame(height: PhoneTabBarMetrics.reserved) }
        }
    }
  }

  private func pushBinding(_ tab: SerenityPhoneTab) -> Binding<Bool> {
    Binding(
      get: { SerenityPhoneTab.pushedSection(for: tab, selected: appState.selectedSection) != nil },
      set: { presented in
        guard !presented else { return }
        appState.setSection(tab.rootSection)
      }
    )
  }

  private func open(_ link: PhoneDeepLink?) {
    guard let link else { return }
    appState.isPhoneMorePresented = false
    switch link {
    case .capture(let voice):
      if voice {
        Task { await capture.beginListening(holding: false) }
      } else {
        capture.openTyping()
      }
    case .today:
      appState.setSection(.home)
    case .focus:
      appState.setSection(.home)
      appState.isPhoneFocusPresented = appState.activeFocusBlock != nil
    case .routines:
      appState.setSection(.routines)
    case .goal(let id):
      appState.focusedGoalID = id
      appState.setSection(.goals)
    }
  }

  private func runPendingMoreAction() {
    guard let action = pendingMoreAction else { return }
    pendingMoreAction = nil
    switch action {
    case .section(let section):
      appState.setSection(section)
    case .search:
      appState.openGlobalSearch()
    case .help:
      appState.openHelpCenter()
    }
  }
}

/// A tab's root screen, drawn for the phone.
private struct PhoneTabRoot: View {
  let tab: SerenityPhoneTab

  var body: some View {
    switch tab {
    case .home:
      PhoneTodayView()
    case .actionHub:
      PhoneTasksView()
    case .goals:
      PhoneGoalsView()
    case .journal:
      PhoneJournalView()
    }
  }
}

private struct PhoneTabBar: View {
  let selected: SerenityPhoneTab
  let onSelect: (SerenityPhoneTab) -> Void
  @ObservedObject var capture: PhoneCaptureModel

  var body: some View {
    HStack(spacing: 0) {
      if capture.isRecordingFromBar {
        PhoneRecorderStrip(recorder: capture.recorder, armedToCancel: capture.armedToCancel)
      } else {
        ForEach(SerenityPhoneTab.allCases) { tab in
          tabButton(tab)
        }
      }
      PhoneCaptureButton(model: capture, diameter: PhoneTabBarMetrics.captureDiameter, inBar: true)
        .overlay(
          Circle()
            .stroke(SerenityPalette.accent.opacity(capture.isRecordingFromBar ? 0.3 : 0), lineWidth: 4)
            .padding(-3)
            .allowsHitTesting(false)
        )
        .padding(.leading, 6)
        .padding(.trailing, 3)
    }
    .padding(4)
    .background(.regularMaterial, in: Capsule())
    .overlay(Capsule().stroke(SerenityPalette.border, lineWidth: 1))
    .shadow(color: Color.black.opacity(0.18), radius: 14, y: 6)
  }

  private func tabButton(_ tab: SerenityPhoneTab) -> some View {
    let isSelected = tab == selected
    return Button {
      onSelect(tab)
    } label: {
      VStack(spacing: 2) {
        Image(systemName: tab.systemImage)
          .font(.system(size: 19, weight: .semibold))
        Text(tab.title)
          .font(.system(size: 10, weight: .semibold))
      }
      .frame(maxWidth: .infinity, minHeight: 54)
      .foregroundStyle(isSelected ? SerenityPalette.textPrimary : SerenityPalette.textSecondary)
      // Over the bar's material a tint of the text colour reads in light and both dark styles.
      .background(Capsule().fill(isSelected ? SerenityPalette.textPrimary.opacity(0.10) : Color.clear))
      .contentShape(Capsule())
    }
    .buttonStyle(.plain)
    .accessibilityLabel(tab.title)
    .accessibilityAddTraits(isSelected ? [.isSelected] : [])
  }
}

/// What the tabs give way to while the bar's button is held.
private struct PhoneRecorderStrip: View {
  @ObservedObject var recorder: VoiceRecorder
  let armedToCancel: Bool

  var body: some View {
    HStack(spacing: 10) {
      Circle()
        .fill(SerenityPalette.attention)
        .frame(width: 8, height: 8)
      Text(VoiceCaptureView.elapsedText(recorder.elapsed))
        .font(.system(size: 14, weight: .medium))
        .monospacedDigit()
        .foregroundStyle(SerenityPalette.textPrimary)
      HStack(spacing: 2.5) {
        ForEach(Array(recorder.levels.suffix(22).enumerated()), id: \.offset) { _, level in
          Capsule()
            .fill(SerenityPalette.accent)
            .frame(maxWidth: 3)
            .frame(height: max(3, 28 * level))
        }
      }
      .frame(maxWidth: .infinity)
      .animation(.linear(duration: 0.08), value: recorder.levels)
      Label(armedToCancel ? "release to cancel" : "slide to cancel", systemImage: "chevron.left")
        .labelStyle(.titleAndIcon)
        .font(.system(size: 13))
        .foregroundStyle(armedToCancel ? SerenityPalette.attention : SerenityPalette.textSecondary)
        .fixedSize()
    }
    .padding(.leading, 14)
    .padding(.trailing, 6)
    .frame(maxWidth: .infinity, minHeight: 54)
    .accessibilityElement(children: .ignore)
    .accessibilityLabel("Recording. Slide away to cancel.")
  }
}

/// Tap to type, hold to talk. Sliding well away from the button while holding cancels.
struct PhoneCaptureButton: View {
  @ObservedObject var model: PhoneCaptureModel
  var diameter: CGFloat
  var symbol = "mic.fill"
  var inBar = false

  @State private var tracker = CaptureHoldTracker()
  @State private var holdTask: Task<Void, Never>?

  var body: some View {
    Circle()
      .fill(SerenityPalette.primaryActionBackground)
      .overlay(
        Image(systemName: symbol)
          .font(.system(size: diameter * 0.38, weight: .semibold))
          .foregroundStyle(SerenityPalette.primaryActionForeground)
      )
      .frame(width: diameter, height: diameter)
      .scaleEffect(tracker.isPressed ? 0.93 : 1)
      .animation(.easeOut(duration: 0.12), value: tracker.isPressed)
      .contentShape(Circle())
      .gesture(pressGesture)
      .accessibilityElement()
      .accessibilityLabel("Capture: tap to type, hold to talk")
      .accessibilityAddTraits(.isButton)
      .accessibilityAction { model.openTyping() }
      .accessibilityAction(named: "Talk") { Task { await model.beginListening(holding: false) } }
  }

  private var pressGesture: some Gesture {
    DragGesture(minimumDistance: 0, coordinateSpace: .local)
      .onChanged { value in
        if !tracker.isPressed {
          tracker.press(at: Date())
          holdTask = Task { @MainActor in
            try? await Task.sleep(nanoseconds: UInt64(CaptureHoldTracker.holdDelay * 1_000_000_000))
            guard !Task.isCancelled, tracker.holdBegins(at: Date()) else { return }
            await model.beginListening(holding: true, fromBar: inBar)
          }
        }
        tracker.move(width: value.translation.width, height: value.translation.height)
        if model.armedToCancel != tracker.armedToCancel {
          model.armedToCancel = tracker.armedToCancel
        }
      }
      .onEnded { _ in
        holdTask?.cancel()
        holdTask = nil
        switch tracker.release() {
        case .tap:
          model.tapped()
        case .finish:
          model.releaseHold(cancel: false)
        case .cancel:
          model.releaseHold(cancel: true)
        case .none:
          break
        }
      }
  }
}

private struct PhoneMoreSheet: View {
  @EnvironmentObject private var appState: AppState
  let onChoose: (PhoneMoreAction) -> Void

  var body: some View {
    NavigationStack {
      List {
        Section {
          ForEach(PhoneMoreMenu.sections) { section in
            row(section.title, detail: PhoneMoreMenu.detail(for: section), systemImage: section.systemImage) {
              onChoose(.section(section))
            }
          }
        }

        Section {
          row("Search", detail: nil, systemImage: "magnifyingglass") { onChoose(.search) }
          row("Help", detail: nil, systemImage: "questionmark.circle") { onChoose(.help) }
          Picker(selection: Binding(
            get: { appState.themePreference },
            set: { appState.setThemePreference($0) }
          )) {
            ForEach(AppThemePreference.allCases) { theme in
              Text(theme.title).tag(theme)
            }
          } label: {
            Label("Appearance", systemImage: appState.themePreference.topBarSymbol)
          }
        }

        Section {
          Text("Board and project setup, writing the stand-up, integrations setup, Cost Center, databases and the Claude connection stay on the Mac.")
            .font(SerenityType.body)
            .foregroundStyle(SerenityPalette.textSecondary)
        }
      }
      .navigationTitle("More")
      .navigationBarTitleDisplayMode(.inline)
      .toolbar {
        ToolbarItem(placement: .confirmationAction) {
          Button("Done") { appState.isPhoneMorePresented = false }
        }
      }
    }
    .presentationDetents([.medium, .large])
    .presentationDragIndicator(.visible)
  }

  private func row(_ title: String, detail: String?, systemImage: String, action: @escaping () -> Void) -> some View {
    Button(action: action) {
      HStack(spacing: 12) {
        Image(systemName: systemImage)
          .font(.system(size: 15, weight: .semibold))
          .foregroundStyle(SerenityPalette.accent)
          .frame(width: 28)
        VStack(alignment: .leading, spacing: 2) {
          Text(title)
            .font(SerenityType.bodyLarge)
            .foregroundStyle(SerenityPalette.textPrimary)
          if let detail, !detail.isEmpty {
            Text(detail)
              .font(SerenityType.body)
              .foregroundStyle(SerenityPalette.textSecondary)
          }
        }
        Spacer(minLength: 8)
        Image(systemName: "chevron.right")
          .font(.system(size: 12, weight: .semibold))
          .foregroundStyle(SerenityPalette.textSecondary)
      }
      .frame(minHeight: SerenityTouchMetrics.minimumTarget)
      .contentShape(Rectangle())
    }
    .buttonStyle(.plain)
  }
}
#endif
