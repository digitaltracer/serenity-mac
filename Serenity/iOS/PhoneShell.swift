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

struct SerenityPhoneTabShell: View {
  @EnvironmentObject private var appState: AppState
  @Environment(\.accessibilityReduceMotion) private var reduceMotion
  @StateObject private var capture = PhoneCaptureModel()
  @StateObject private var land = PhoneLand()
  @StateObject private var sheets = PhoneSheets()
  @StateObject private var pages = PhonePages.shared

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

      GeometryReader { box in
        PhoneTabBar(
          selected: SerenityPhoneTab.containing(appState.selectedSection),
          onSelect: { tabSelection.wrappedValue = $0 },
          capture: capture,
          foot: box.safeAreaInsets.bottom
        )
        .frame(maxHeight: .infinity, alignment: .bottom)
        .offset(y: hidesBar ? 160 : 0)
        .opacity(hidesBar ? 0 : 1)
        .accessibilityHidden(hidesBar || sheets.sheet != nil || !pages.stack.isEmpty || (!capture.isHidden && !capture.isRecordingFromBar))
        .animation(SerenityLook.Motion.calm(SerenityLook.Motion.ease(0.6), reduceMotion), value: hidesBar)
      }
      // It stays at the foot, under the keyboard.
      .ignoresSafeArea(.keyboard)
      // Above the capture sheet's dimming while the bar itself is the recorder.
      .zIndex(capture.isRecordingFromBar ? 2 : 0)

      PhoneCaptureOverlay(model: capture)
        .zIndex(1)
      PhonePagesHost(pages: pages)
        .accessibilityHidden(sheets.sheet != nil || pages.stack.isEmpty)
        .allowsHitTesting(!pages.stack.isEmpty)
        .zIndex(3)
      PhoneSheetHost(sheets: sheets)
        .accessibilityHidden(sheets.sheet == nil)
        .allowsHitTesting(sheets.sheet != nil)
        .zIndex(4)
    }
    .environmentObject(capture)
    .environmentObject(land)
    .environmentObject(sheets)
    .environmentObject(pages)
    .background { PhoneSkyFollower(land: land, stage: land.stage, isInSight: pages.stack.isEmpty) }
    .onAppear { capture.appState = appState }
    .onChange(of: appState.selectedSection, initial: true) { was, section in
      // What has no tab is a page over the tab you were on.
      guard let page = PhonePages.Page(section) else { return }
      pages.open(page)
      appState.setSection(PhonePages.Page(was) == nil ? SerenityPhoneTab.containing(was).rootSection : .home)
    }
    .onChange(of: appState.journalComposeRequested, initial: true) { _, asked in
      guard asked else { return }
      appState.journalComposeRequested = false
      pages.closeAll()
      sheets.open(.write(JournalDraft()))
    }
    .onChange(of: appState.isPhoneMorePresented, initial: true) { _, on in
      guard on else { return }
      appState.isPhoneMorePresented = false
      pages.open(.menu)
    }
    .onChange(of: appState.activeFocusBlock?.id) { _, id in
      if id == nil { appState.isPhoneFocusPresented = false }
    }
    .onChange(of: appState.phoneDeepLink, initial: true) { _, url in
      guard let url else { return }
      appState.phoneDeepLink = nil
      open(PhoneDeepLink(url))
    }
    // Set by a notification, a key, or an iPad that was wide a moment ago. The shell answers, whatever else is open.
    .onChange(of: appState.isShutdownPresented, initial: true) { _, asked in
      guard asked else { return }
      appState.isShutdownPresented = false
      sheets.ask(for: .closeDay(PhoneClosing()), appState)
    }
    .onChange(of: appState.isInboxTriagePresented, initial: true) { _, asked in
      guard asked else { return }
      appState.isInboxTriagePresented = false
      sheets.ask(for: .triage, appState)
    }
    .onChange(of: appState.isHelpCenterPresented, initial: true) { _, asked in
      guard asked else { return }
      appState.closeHelpCenter()
      sheets.leave(appState)
      pages.open(.help)
    }
    .onChange(of: appState.isGlobalSearchPresented, initial: true) { _, asked in
      guard asked else { return }
      appState.closeGlobalSearch()
      sheets.leave(appState)
      pages.open(.search)
    }
    .onChange(of: appState.isPhoneFocusPresented) { _, on in
      // The clock is on Today, under every page.
      if on { pages.closeAll() }
    }
  }

  private var isCovered: Bool { !capture.isHidden || sheets.sheet != nil || !pages.stack.isEmpty }

  private var tabSelection: Binding<SerenityPhoneTab> {
    Binding(
      get: { SerenityPhoneTab.containing(appState.selectedSection) },
      // Choosing the tab you are on clears its push, like the system tab bar.
      set: { tab in
        if tab == SerenityPhoneTab.containing(appState.selectedSection) { appState.phoneTabAgain += 1 }
        appState.setSection(tab.rootSection)
      }
    )
  }

  private func tabStack(_ tab: SerenityPhoneTab) -> some View {
    PhoneTabRoot(tab: tab)
      .frame(maxWidth: .infinity, maxHeight: .infinity)
      .environment(\.phoneTabIsShown, SerenityPhoneTab.containing(appState.selectedSection) == tab)
      .toolbar(.hidden, for: .tabBar)
      // On each tab, because a tab view does not pass it on.
      .accessibilityHidden(isCovered)
  }

  private func open(_ link: PhoneDeepLink?) {
    guard let link else { return }
    pages.closeAll()
    sheets.close()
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

}

/// A tab's root screen, drawn for the phone.
private struct PhoneTabRoot: View {
  let tab: SerenityPhoneTab

  var body: some View {
    switch tab {
    case .today:
      PhoneTodayView()
    case .plan:
      PhonePlanView()
    case .routines:
      PhoneRoutinesView()
    case .journal:
      PhoneJournalView()
    }
  }
}

/// Keeps the clock readable over the landscape, and as usual over anything else.
struct PhoneSkyFollower: View {
  let land: PhoneLand
  @ObservedObject var stage: LandscapeStage
  let isInSight: Bool

  var body: some View {
    Color.clear
      .onChange(of: stage.takesDarkText) { if isInSight { land.followStatusBar() } }
      .onChange(of: isInSight, initial: true) { _, on in if on { land.followStatusBar() } else { PhoneStatusBar.set(.default) } }
  }
}

private struct PhoneTabBar: View {
  let selected: SerenityPhoneTab
  let onSelect: (SerenityPhoneTab) -> Void
  @ObservedObject var capture: PhoneCaptureModel
  /// The height of the home indicator's strip, 0 on a phone with a button.
  let foot: CGFloat

  @EnvironmentObject private var appState: AppState
  @EnvironmentObject private var sheets: PhoneSheets
  @Environment(\.accessibilityReduceMotion) private var reduceMotion
  @Namespace private var marker

  private var talks: Bool { appState.defaultQuickCaptureCredentialID != nil }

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
      PhoneCaptureButton(model: capture, talks: talks) {
        // On Journal the words go onto the page. Everywhere else they are sorted.
        if selected == .journal { sheets.open(.write(JournalDraft(listens: talks))) } else { capture.tapped() }
      }
    }
    .padding(.horizontal, 20)
    // 26 from the glass, as drawn; closer on a phone without the home indicator.
    .padding(.bottom, foot > 0 ? 26 - foot : 14)
    .background(alignment: .bottom) {
      // Solid from the top of the bar down, so nothing shows between it and the round button.
      LinearGradient(stops: [.init(color: PhoneLook.background.opacity(0), location: 0), .init(color: PhoneLook.background, location: 0.38)], startPoint: .top, endPoint: .bottom)
        .frame(height: 148)
        .padding(.bottom, -foot)
        .allowsHitTesting(false)
        .accessibilityHidden(true)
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
  let tapped: () -> Void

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
      .accessibilityAction { tapped() }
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
          tapped()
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

#endif
