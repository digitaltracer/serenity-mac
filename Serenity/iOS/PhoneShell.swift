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
  static let height: CGFloat = 66
  /// Room the old screens keep clear under their content so the bar never covers the last row.
  static let reserved: CGFloat = height + 14
}

private enum PhoneMoreAction: Equatable {
  case section(AppSection)
  case search
  case help
  case startFocus
  case dayPlan
  case closeDay
}

struct SerenityPhoneTabShell: View {
  @EnvironmentObject private var appState: AppState
  @Environment(\.accessibilityReduceMotion) private var reduceMotion
  @StateObject private var capture = PhoneCaptureModel()
  @State private var pendingMoreAction: PhoneMoreAction?
  @State private var startsFocus = false
  @State private var showsDayPlan = false

  /// Focus on Today has the screen to itself.
  private var hidesBar: Bool {
    appState.hidesPhoneBar || (appState.isPhoneFocusPresented && appState.activeFocusBlock != nil && appState.selectedSection == .home)
  }

  var body: some View {
    ZStack(alignment: .bottom) {
      TabView(selection: tabSelection) {
        ForEach(SerenityPhoneTab.allCases) { tab in
          tabStack(tab)
            .tag(tab)
        }
      }
      .environmentObject(capture)
      .accessibilityHidden(!capture.isHidden)

      GeometryReader { box in
        PhoneTabBar(
          selected: SerenityPhoneTab.containing(appState.selectedSection),
          onSelect: { appState.setSection($0.rootSection) },
          capture: capture,
          foot: box.safeAreaInsets.bottom
        )
        .frame(maxHeight: .infinity, alignment: .bottom)
        .offset(y: hidesBar ? 160 : 0)
        .opacity(hidesBar ? 0 : 1)
        .accessibilityHidden(hidesBar || (!capture.isHidden && !capture.isRecordingFromBar))
        .animation(SerenityLook.Motion.calm(SerenityLook.Motion.ease(0.6), reduceMotion), value: hidesBar)
      }
      // It stays at the foot, under the keyboard.
      .ignoresSafeArea(.keyboard)
      // Above the capture sheet's dimming while the bar itself is the recorder.
      .zIndex(capture.isRecordingFromBar ? 2 : 0)

      PhoneCaptureOverlay(model: capture)
        .zIndex(1)
    }
    .onAppear { capture.appState = appState }
    .onChange(of: appState.activeFocusBlock?.id) { _, id in
      if id == nil { appState.isPhoneFocusPresented = false }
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
    .sheet(isPresented: $startsFocus) {
      NavigationStack {
        ScrollView { FocusStartPopover().padding(16) }
          .navigationTitle("Start focus")
          .navigationBarTitleDisplayMode(.inline)
      }
      .environmentObject(appState)
      .presentationDetents([.medium, .large])
      .presentationDragIndicator(.visible)
    }
    .sheet(isPresented: $showsDayPlan) {
      NavigationStack {
        ScrollView { TodayPlanPanel().padding(16) }
          .navigationTitle("Today's plan")
          .navigationBarTitleDisplayMode(.inline)
          .toolbar { ToolbarItem(placement: .confirmationAction) { Button("Done") { showsDayPlan = false } } }
      }
      .environmentObject(appState)
      .presentationDragIndicator(.visible)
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
        // Routines still has its title and plus in the system's bar.
        .toolbar(tab == .routines ? .visible : .hidden, for: .navigationBar)
        .toolbar(.hidden, for: .tabBar)
        .safeAreaInset(edge: .bottom, spacing: 0) { Color.clear.frame(height: PhoneTabBarMetrics.reserved) }
        .navigationDestination(isPresented: pushBinding(tab)) {
          Group {
            if let pushed = SerenityPhoneTab.pushedSection(for: tab, selected: appState.selectedSection) {
              if pushed == .goals {
                PhoneGoalsView()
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
    case .startFocus:
      startsFocus = true
    case .dayPlan:
      showsDayPlan = true
    case .closeDay:
      appState.isShutdownPresented = true
    }
  }
}

/// A tab's root screen, drawn for the phone.
private struct PhoneTabRoot: View {
  let tab: SerenityPhoneTab

  var body: some View {
    switch tab {
    case .today:
      PhoneTodayView()
    case .plan:
      PhoneTasksView()
    case .routines:
      PhoneRoutinesView()
    case .journal:
      PhoneJournalView()
    }
  }
}

private struct PhoneTabBar: View {
  let selected: SerenityPhoneTab
  let onSelect: (SerenityPhoneTab) -> Void
  @ObservedObject var capture: PhoneCaptureModel
  /// The height of the home indicator's strip, 0 on a phone with a button.
  let foot: CGFloat

  @EnvironmentObject private var appState: AppState
  @Environment(\.accessibilityReduceMotion) private var reduceMotion
  @Namespace private var marker

  var body: some View {
    HStack(spacing: 10) {
      Group {
        if capture.isRecordingFromBar {
          PhoneRecorderStrip(recorder: capture.recorder, armedToCancel: capture.armedToCancel)
        } else {
          HStack(spacing: 0) {
            ForEach(SerenityPhoneTab.allCases) { tab in tabButton(tab) }
          }
        }
      }
      .padding(5)
      .frame(height: PhoneTabBarMetrics.height)
      .background(PhoneLook.bar, in: Capsule())
      .shadow(color: .black.opacity(0.3), radius: 14, y: 12)
      PhoneCaptureButton(model: capture, talks: appState.defaultQuickCaptureCredentialID != nil)
    }
    .padding(.horizontal, 20)
    // 26 from the glass, as drawn; closer on a phone without the home indicator.
    .padding(.bottom, foot > 0 ? 26 - foot : 14)
    .background(alignment: .bottom) {
      if selected == .today {
        LinearGradient(stops: [.init(color: PhoneLook.background.opacity(0), location: 0), .init(color: PhoneLook.background, location: 0.62)], startPoint: .top, endPoint: .bottom)
          .frame(height: 136)
          .padding(.bottom, -foot)
          .allowsHitTesting(false)
          .accessibilityHidden(true)
      }
    }
    .animation(SerenityLook.Motion.calm(SerenityLook.Motion.marker, reduceMotion), value: selected)
  }

  private func tabButton(_ tab: SerenityPhoneTab) -> some View {
    let isOn = tab == selected
    return Button { onSelect(tab) } label: {
      VStack(spacing: 2) {
        SerenityIconView(tab.icon)
        Text(tab.title).look(PhoneText.tab).lineLimit(1).minimumScaleFactor(0.7)
      }
      .frame(maxWidth: .infinity, maxHeight: .infinity)
      .foregroundStyle(PhoneLook.onBar.opacity(isOn ? 1 : 0.62))
      .background {
        if isOn { Capsule().fill(PhoneLook.onBar.opacity(0.14)).matchedGeometryEffect(id: "marker", in: marker) }
      }
      .contentShape(Capsule())
    }
    .buttonStyle(.plain)
    .accessibilityLabel(tab.title)
    .accessibilityAddTraits(isOn ? [.isSelected] : [])
  }
}

/// What the tabs give way to while the button is held.
private struct PhoneRecorderStrip: View {
  @ObservedObject var recorder: VoiceRecorder
  let armedToCancel: Bool

  var body: some View {
    HStack(spacing: 10) {
      Text(VoiceCaptureView.elapsedText(recorder.elapsed)).look(PhoneText.button).monospacedDigit()
      PhoneVoiceBars(levels: recorder.levels, count: 20, height: 34)
        .frame(maxWidth: .infinity)
      Text(armedToCancel ? "Let go to cancel" : "Slide away to cancel").look(PhoneText.tileName).opacity(armedToCancel ? 1 : 0.62).fixedSize()
    }
    .foregroundStyle(PhoneLook.onBar)
    .padding(.horizontal, 16)
    .frame(maxWidth: .infinity, maxHeight: .infinity)
    .accessibilityElement(children: .ignore)
    .accessibilityLabel("Recording. Slide away to cancel.")
  }
}

/// The warm button beside the tabs. Tap to say it, or hold and let go; with no AI provider a tap types.
struct PhoneCaptureButton: View {
  @ObservedObject var model: PhoneCaptureModel
  let talks: Bool

  @State private var tracker = CaptureHoldTracker()
  @State private var holdTask: Task<Void, Never>?

  var body: some View {
    Circle()
      .fill(LinearGradient(colors: [Color(red: 0.953, green: 0.604, blue: 0.388), Color(red: 0.875, green: 0.416, blue: 0.208)], startPoint: UnitPoint(x: 0.33, y: 0), endPoint: UnitPoint(x: 0.67, y: 1)))
      .overlay(SerenityIconView(talks ? .microphone : .plus, size: 27).foregroundStyle(.white))
      .frame(width: PhoneTabBarMetrics.height, height: PhoneTabBarMetrics.height)
      .shadow(color: Color(red: 0.706, green: 0.314, blue: 0.122).opacity(0.5), radius: 10, y: 9)
      .scaleEffect(tracker.isPressed ? 0.93 : 1)
      .animation(.easeOut(duration: 0.12), value: tracker.isPressed)
      .contentShape(Circle())
      .gesture(pressGesture)
      .accessibilityElement()
      .accessibilityLabel(talks ? "Say anything" : "Add")
      .accessibilityAddTraits(.isButton)
      .accessibilityAction { model.tapped() }
      .accessibilityAction(named: talks ? "Type" : "Talk") { if talks { model.openTyping() } else { Task { await model.beginListening(holding: false) } } }
  }

  private var pressGesture: some Gesture {
    DragGesture(minimumDistance: 0, coordinateSpace: .local)
      .onChanged { value in
        if !tracker.isPressed {
          tracker.press(at: Date())
          holdTask = Task { @MainActor in
            try? await Task.sleep(nanoseconds: UInt64(CaptureHoldTracker.holdDelay * 1_000_000_000))
            guard !Task.isCancelled, tracker.holdBegins(at: Date()) else { return }
            await model.beginListening(holding: true)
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

/// The clock and battery over the landscape follow its light, which the system cannot know.
enum PhoneStatusBar {
  private static var style = UIStatusBarStyle.default
  private static var hooked: Set<ObjectIdentifier> = []

  @MainActor
  static func set(_ next: UIStatusBarStyle) {
    style = next
    guard let root = UIApplication.shared.connectedScenes.compactMap({ ($0 as? UIWindowScene)?.windows.first { $0.isKeyWindow } ?? ($0 as? UIWindowScene)?.windows.first }).first?.rootViewController else { return }
    hook(type(of: root))
    root.setNeedsStatusBarAppearanceUpdate()
  }

  /// SwiftUI's root controller has no public way to be asked, so it gets the answer here.
  private static func hook(_ type: UIViewController.Type) {
    guard hooked.insert(ObjectIdentifier(type)).inserted else { return }
    let own: @convention(block) (AnyObject) -> Int = { _ in style.rawValue }
    let child: @convention(block) (AnyObject) -> UIViewController? = { _ in nil }
    class_replaceMethod(type, #selector(getter: UIViewController.preferredStatusBarStyle), imp_implementationWithBlock(own), "q@:")
    class_replaceMethod(type, #selector(getter: UIViewController.childForStatusBarStyle), imp_implementationWithBlock(child), "@@:")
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
          row("Start focus", detail: "On anything, for any length", systemImage: "timer") { onChoose(.startFocus) }
          row("Today's plan", detail: "Every session and meeting, hour by hour", systemImage: "calendar.day.timeline.left") { onChoose(.dayPlan) }
          row("Close the day", detail: appState.isShutdownDone ? "Closed. Open it again" : "Settle what is open, pick tomorrow's three", systemImage: "moon") { onChoose(.closeDay) }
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
