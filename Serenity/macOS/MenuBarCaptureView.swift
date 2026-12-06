import SwiftUI

/// Capture without raising the app. It takes the same path as Home, so `/slack`,
/// `/github`, `journal:` and the AI all work here too.
struct MenuBarCaptureView: View {
  @ObservedObject var appState: AppState
  @Environment(\.openWindow) private var openWindow

  @State private var text = ""
  @State private var submitting = false
  @FocusState private var fieldFocused: Bool

  private var canSubmit: Bool {
    !submitting && !text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
  }

  var body: some View {
    VStack(alignment: .leading, spacing: 12) {
      HStack(spacing: 8) {
        TextField("Capture a task…", text: $text)
          .textFieldStyle(.plain)
          .focused($fieldFocused)
          .onSubmit { submit() }
          .serenityInputField()

        Button {
          VoiceCapturePanelController.shared.show()
        } label: {
          Image(systemName: "mic.fill")
            .font(SerenityType.scaledSystem(size: 12, weight: .semibold))
            .foregroundStyle(SerenityPalette.accent)
            .frame(width: 26, height: 26)
        }
        .buttonStyle(.plain)
        .accessibilityLabel("Voice capture")
        .help("Voice capture (Option-Space)")

        Button {
          submit()
        } label: {
          Image(systemName: "arrow.up")
            .font(SerenityType.scaledSystem(size: 12, weight: .bold))
            .frame(width: 12, height: 14)
        }
        .buttonStyle(SerenityPrimaryButtonStyle())
        .disabled(!canSubmit)
      }

      if appState.pendingAIQuickCapturePreview != nil || appState.pendingCaptureDraft != nil {
        Text("A draft is waiting for your review in Serenity.")
          .font(SerenityType.caption)
          .foregroundStyle(SerenityPalette.textSecondary)
      }

      Divider()
        .overlay(SerenityPalette.thinBorder)

      summary

      Divider()
        .overlay(SerenityPalette.thinBorder)

      HStack {
        Button("Open Serenity") {
          if !NSApp.windows.contains(where: { $0.isVisible && $0.canBecomeMain }) {
            openWindow(id: "main")
          }
          NSApp.setActivationPolicy(.regular)
          NSApp.activate(ignoringOtherApps: true)
          appState.setSection(.home)
        }
        .buttonStyle(.plain)
        .foregroundStyle(SerenityPalette.accent)

        Spacer()

        Button("Quit") {
          NSApp.terminate(nil)
        }
        .buttonStyle(.plain)
        .foregroundStyle(SerenityPalette.textSecondary)
      }
      .font(SerenityType.bodyMedium)
    }
    .padding(14)
    .frame(width: 320)
    .onAppear { fieldFocused = true }
  }

  @ViewBuilder
  private var summary: some View {
    let overdue = appState.overdueTasks.count
    let today = appState.todayTasks.filter { !$0.completed }.count

    if overdue == 0 && today == 0 {
      Text("Nothing due today.")
        .font(SerenityType.body)
        .foregroundStyle(SerenityPalette.textSecondary)
    } else {
      VStack(alignment: .leading, spacing: 6) {
        if overdue > 0 {
          Label("\(overdue) overdue", systemImage: "exclamationmark.triangle.fill")
            .foregroundStyle(.red)
        }
        if today > 0 {
          Label("\(today) due today", systemImage: "sun.max.fill")
            .foregroundStyle(SerenityPalette.textPrimary)
        }
      }
      .font(SerenityType.body)
    }
  }

  private func submit() {
    guard canSubmit else { return }
    let input = text
    submitting = true

    Task {
      defer { submitting = false }
      if await appState.submitCapture(input, credentialID: appState.defaultQuickCaptureCredentialID) {
        text = ""
      }
    }
  }
}
