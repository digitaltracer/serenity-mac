import SwiftUI
#if canImport(UIKit)
import UIKit
#endif

@main
struct SerenityIOSApp: App {
  @UIApplicationDelegateAdaptor(SerenityIOSAppDelegate.self) private var appDelegate
  @StateObject private var appState: AppState
  @Environment(\.scenePhase) private var scenePhase

  init() {
    SettingsSyncCoordinator.shared.start()
    let state = AppState()
    NudgeResponder.shared.appState = state
    _appState = StateObject(wrappedValue: state)
    PhoneWidgetBridge.shared.start(state)
  }

  var body: some Scene {
    WindowGroup {
      SerenityAppScene(appState: appState)
        .onAppear {
          appDelegate.appState = appState
          UIApplication.shared.registerForRemoteNotifications()
        }
        .onChange(of: scenePhase) { _, phase in
          // Picks up AI keys from iCloud Keychain and widget taps made while the app was away.
          switch phase {
          case .active:
            // iCloud's signals can go missing.
            appState.triggerICloudSync()
            Task {
              await appState.refreshAIWorkflows()
              await PhoneWidgetBridge.shared.drainQueue()
            }
          case .background:
            PhoneWidgetBridge.shared.publish(force: true)
          default:
            break
          }
        }
    }
  }
}

/// Receives CloudKit silent pushes for the SerenityZone subscription on iOS.
final class SerenityIOSAppDelegate: NSObject, UIApplicationDelegate {
  weak var appState: AppState?

  func application(_ application: UIApplication, didFinishLaunchingWithOptions launchOptions: [UIApplication.LaunchOptionsKey: Any]? = nil) -> Bool {
    NudgeResponder.shared.install()
    return true
  }

  func application(
    _ application: UIApplication,
    didReceiveRemoteNotification userInfo: [AnyHashable: Any],
    fetchCompletionHandler completionHandler: @escaping (UIBackgroundFetchResult) -> Void
  ) {
    Task { @MainActor in
      appState?.handleICloudRemoteNotification()
      completionHandler(.newData)
    }
  }

  func application(
    _ application: UIApplication,
    didFailToRegisterForRemoteNotificationsWithError error: Error
  ) {
    AppLogger.error("Remote notification registration failed: \(error.localizedDescription)")
  }
}
