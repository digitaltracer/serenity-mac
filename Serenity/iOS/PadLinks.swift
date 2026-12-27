#if os(iOS)
import SwiftUI

/// Widgets, links and the question after a meeting, answered by the iPad's own window. On the iPhone the shell does it.
struct PadLinks: ViewModifier {
  @EnvironmentObject private var appState: AppState

  func body(content: Content) -> some View {
    content.onChange(of: appState.phoneDeepLink, initial: true) { _, url in
      guard let url else { return }
      appState.phoneDeepLink = nil
      switch PhoneDeepLink(url) {
      case .capture(true) where appState.meetingFollowUp != nil: appState.isVoiceCapturePresented = true
      case .capture(true):
        appState.setSection(.home)
        // Once Today is there to listen.
        Task {
          try? await Task.sleep(for: .milliseconds(400))
          NotificationCenter.default.post(name: .deskVoiceRequested, object: nil)
        }
      case .capture(false): appState.focusQuickCapture()
      case .today, .focus: appState.setSection(.home)
      case .routines: appState.setSection(.routines)
      case .goal(let id):
        appState.focusedGoalID = id
        appState.setSection(.goals)
      case nil: break
      }
    }
  }
}
#endif
