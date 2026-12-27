#if os(macOS)
import SwiftUI

/// The add box on its own, already listening: over another app, or asking about a meeting that is over.
struct DeskVoiceStage: View {
  let close: () -> Void
  @EnvironmentObject private var appState: AppState
  @StateObject private var desk: DeskModel
  @Environment(\.accessibilityReduceMotion) private var reduceMotion
  @Environment(\.colorScheme) private var scheme
  /// The change that was made here. It is shown for a moment before all of this goes.
  @State private var done: String?
  @State private var problem: String?
  private let listens: Bool

  @MainActor init(desk: DeskModel? = nil, listens: Bool = true, close: @escaping () -> Void) {
    _desk = StateObject(wrappedValue: desk ?? DeskModel())
    self.listens = listens
    self.close = close
  }

  var body: some View {
    VStack(spacing: 12) {
      if done == nil { card.transition(.opacity.combined(with: .scale(scale: 0.985))) } else { DeskMessage().transition(.opacity) }
    }
    .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
    .padding(EdgeInsets(top: 30, leading: 50, bottom: 40, trailing: 50))
    .animation(SerenityLook.Motion.calm(SerenityLook.Motion.ease(0.3), reduceMotion), value: done)
    .modifier(DeskMenuLayer(desk: desk))
    // The page underneath has its own menus.
    .transformPreference(DeskMenuKey.self) { $0 = nil }
    .background { Button("Close", action: leave).keyboardShortcut(.cancelAction).buttonStyle(.plain).opacity(0).accessibilityHidden(true) }
    .environmentObject(desk)
    .task {
      desk.add.appState = appState
      guard listens else { return }
      await desk.add.hear()
      if desk.add.voice == .off { desk.focus = .add }
    }
    .onDisappear {
      desk.add.clear()
      appState.meetingFollowUp = nil
    }
    .onChange(of: appState.undoToast?.id) { _, id in
      guard let id, done == nil, !desk.add.isInUse else { return }
      done = id.uuidString
      Task {
        try? await Task.sleep(for: .seconds(3))
        close()
      }
    }
    .onChange(of: appState.activeAlert?.message) { _, message in
      // The main window may be closed or behind another app.
      guard let message, let title = appState.activeAlert?.title else { return }
      problem = "\(title). \(message)"
      appState.activeAlert = nil
      desk.focus = .add
    }
    .onChange(of: appState.pendingCaptureDraft != nil) { _, waits in if waits { problem = "A draft is waiting on Today in Serenity." } }
  }

  private var card: some View {
    VStack(alignment: .leading, spacing: 0) {
      if let meeting = appState.meetingFollowUp {
        VStack(alignment: .leading, spacing: 2) {
          Text(verbatim: "Anything from \(meeting.title)?").look(DeskText.style(17, .semibold, tracking: -0.012)).foregroundStyle(DeskLook.ink).accessibilityAddTraits(.isHeader)
          Text(verbatim: "What you owe, what to check, what to book. Each task notes where it came from.").look(DeskText.detail).foregroundStyle(DeskLook.mid)
        }
        .padding(EdgeInsets(top: 5, leading: 8, bottom: 12, trailing: 8))
      }
      DeskAddBox(add: desk.add, floats: false)
      HStack(spacing: 12) {
        Text(verbatim: problem ?? hint).look(DeskText.detail).foregroundStyle(problem == nil ? DeskLook.dim : DeskLook.late).fixedSize(horizontal: false, vertical: true)
        Spacer(minLength: 0)
        if appState.meetingFollowUp != nil { Button("Nothing came up", action: leave).buttonStyle(DeskQuietStyle(look: .faint, height: 22, padding: 0, text: DeskText.detail)) }
      }
      .padding(EdgeInsets(top: 10, leading: 8, bottom: 2, trailing: 8))
    }
    .padding(10)
    .frame(maxWidth: 600)
    // The shadow belongs to the card alone, not to what lies on it.
    .background { RoundedRectangle(cornerRadius: 18, style: .continuous).fill(DeskLook.panel).shadow(color: .black.opacity(scheme == .dark ? 0.45 : 0.2), radius: 18, y: 10) }
    .overlay(RoundedRectangle(cornerRadius: 18, style: .continuous).strokeBorder(DeskLook.hairline, lineWidth: 1).allowsHitTesting(false))
  }

  private var hint: String {
    switch desk.add.voice {
    case .listening: "⌥Space again, or let go of it, to stop"
    case .sorting, .parting: "Nothing is saved before you have seen it"
    case .off: "↩ adds it, esc leaves"
    }
  }

  /// One thing at a time: the menu, then all of it.
  private func leave() { if desk.menu != nil { desk.menu = nil } else { close() } }
}
#endif
