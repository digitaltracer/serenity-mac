import AppKit
import ServiceManagement

/// "Keep running at login": macOS's own login item, so Serenity can prepare Work nudges with no window open.
@MainActor
final class LoginItem: ObservableObject {
  static let shared = LoginItem()

  enum State: Equatable {
    case off
    case on
    /// Registered, but waiting for you to allow it in System Settings › Login Items.
    case needsApproval
  }

  @Published private(set) var state: State = .off
  @Published private(set) var lastError: String?
  /// Set when macOS opened Serenity at login, so it starts with no window.
  private(set) var launchedAtLogin = false

  var isOn: Bool { state != .off }

  private init() {
    refresh()
  }

  func refresh() {
    switch SMAppService.mainApp.status {
    case .enabled: state = .on
    case .requiresApproval: state = .needsApproval
    default: state = .off
    }
  }

  func set(_ on: Bool) {
    lastError = nil
    do {
      if on {
        try SMAppService.mainApp.register()
      } else {
        try SMAppService.mainApp.unregister()
      }
    } catch {
      lastError = error.localizedDescription
    }
    refresh()
  }

  func openSystemSettings() {
    SMAppService.openSystemSettingsLoginItems()
  }

  /// True once, for the first window after a login launch.
  func consumeLoginLaunch() -> Bool {
    defer { launchedAtLogin = false }
    return launchedAtLogin
  }

  /// Read from the launch Apple event; call from `applicationWillFinishLaunching`.
  func noteLaunchEvent() {
    let event = NSAppleEventManager.shared().currentAppleEvent
    launchedAtLogin = event?.eventID == kAEOpenApplication
      && event?.paramDescriptor(forKeyword: keyAEPropData)?.enumCodeValue == keyAELaunchedAsLogInItem
  }
}
