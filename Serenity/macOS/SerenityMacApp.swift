import SwiftUI
#if canImport(AppKit)
import AppKit
#endif

@main
struct SerenityMacApp: App {
  @NSApplicationDelegateAdaptor(SerenityMacAppDelegate.self) private var appDelegate
  @StateObject private var appState: AppState
  private let menuBarClock: MenuBarClock

  init() {
    DotEnv.loadIfPresent()
    SettingsSyncCoordinator.shared.start()
    let state = AppState()
    NudgeResponder.shared.appState = state
    _appState = StateObject(wrappedValue: state)
    menuBarClock = MenuBarClock(appState: state)
  }

  var body: some Scene {
    WindowGroup(id: "main") {
      SerenityAppScene(appState: appState)
        .frame(minWidth: 1080, minHeight: 680)
        .onAppear {
          VoiceCapturePanelController.shared.install(appState: appState)
          ClaudeBridgeController.shared.install(appState: appState)
        }
    }
    .windowStyle(.hiddenTitleBar)
    .defaultSize(width: 1280, height: 820)
    .commands {
      CommandGroup(after: .newItem) {
        Button("Find") {
          appState.openGlobalSearch()
        }
        .keyboardShortcut("k", modifiers: [.command])

        Button("Find in List") {
          appState.focusSectionSearch()
        }
        .keyboardShortcut("f", modifiers: [.command])

        Divider()

        Button("Add a Task") {
          appState.focusQuickCapture()
        }
        .keyboardShortcut("n", modifiers: [.command, .shift])
      }

      CommandGroup(replacing: .help) {
        Button("Serenity Help") {
          appState.openHelpCenter()
        }
        .keyboardShortcut("/", modifiers: [.command])
      }

      // ⌘1–⌘8, in the order the sidebar lists them; Connections is part of Settings.
      CommandGroup(after: .sidebar) {
        Divider()

        ForEach(Array(AppSection.navigationOrder.filter { $0 != .settings && $0 != .integrations }.enumerated()), id: \.element) { index, section in
          Button(section.title) {
            appState.setSection(section)
          }
          .keyboardShortcut(
            KeyEquivalent(Character("\(index + 1)")),
            modifiers: [.command]
          )
        }
      }

      CommandGroup(replacing: .appSettings) {
        Button("Settings…") {
          appState.setSection(.settings)
        }
        .keyboardShortcut(",", modifiers: [.command])
      }
    }

    MenuBarExtra {
      MenuBarCaptureView(appState: appState)
        .id(appState.themePreference.darkStyle)
    } label: {
      // Carries today's remaining count so the app is glanceable without being
      // opened.
      Label("\(appState.menuBarRemainingCount)", image: "SerenityMenuBarMark")
    }
    .menuBarExtraStyle(.window)
  }
}

/// Receives CloudKit silent pushes for the SerenityZone subscription and
/// forwards them to AppState so the engine can pull deltas.
final class SerenityMacAppDelegate: NSObject, NSApplicationDelegate {
  weak var appState: AppState?

  func applicationWillFinishLaunching(_ notification: Notification) {
    NudgeResponder.shared.install()
    LoginItem.shared.noteLaunchEvent()
  }

  func applicationDidFinishLaunching(_ notification: Notification) {
    // It may run in the menu bar with no window, and has to hear from iCloud there too.
    appState = NudgeResponder.shared.appState
    NSApplication.shared.registerForRemoteNotifications()
    // With no window there is no scene to load data, so start it here.
    Task { @MainActor in
      await NudgeResponder.shared.appState?.bootstrapOnce()
    }
  }

  /// iCloud's signals can go missing, so coming to the front looks for changes itself.
  func applicationDidBecomeActive(_ notification: Notification) {
    appState?.triggerICloudSync()
  }

  /// Serenity keeps running when its window closes; with "Keep running at login" on it also leaves the Dock.
  func applicationShouldTerminateAfterLastWindowClosed(_ sender: NSApplication) -> Bool {
    if LoginItem.shared.isOn {
      NSApp.setActivationPolicy(.accessory)
    }
    return false
  }

  func application(_ application: NSApplication, didReceiveRemoteNotification userInfo: [String: Any]) {
    Task { @MainActor in
      appState?.handleICloudRemoteNotification()
    }
  }

  func application(_ application: NSApplication, didFailToRegisterForRemoteNotificationsWithError error: Error) {
    AppLogger.error("Remote notification registration failed: \(error.localizedDescription)")
  }
}
