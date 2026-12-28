import Combine
import SwiftUI

/// The day at a glance from the menu bar, and a place to add to it without raising the app.
struct MenuBarCaptureView: View {
  @ObservedObject var appState: AppState
  @StateObject private var add = DeskAddModel()
  @State private var focus: DeskFieldID?
  @State private var added = false
  @Environment(\.openWindow) private var openWindow
  @Environment(\.accessibilityReduceMotion) private var reduceMotion

  var body: some View {
    VStack(alignment: .leading, spacing: 0) {
      box
      if appState.pendingAIQuickCapturePreview != nil || appState.pendingCaptureDraft != nil {
        Text("A draft is waiting on Today in Serenity.").look(DeskText.detail).foregroundStyle(DeskLook.mid).padding(EdgeInsets(top: 10, leading: 4, bottom: 0, trailing: 4))
      }
      TimelineView(.everyMinute) { context in glance(DeskDay(appState, now: DeskNow.date(context.date))) }
        .padding(EdgeInsets(top: 18, leading: 4, bottom: 0, trailing: 4))
      HStack {
        Button("Open Serenity", action: open).buttonStyle(DeskQuietStyle(look: .filled, height: 28, padding: 11, text: DeskText.detail))
        Spacer(minLength: 0)
        Button("Quit") { NSApp.terminate(nil) }.buttonStyle(DeskQuietStyle(look: .faint, height: 28, padding: 4, text: DeskText.detail))
      }
      .padding(.top, 16)
    }
    .padding(12)
    .frame(width: 340)
    .background(DeskLook.panel)
    .animation(SerenityLook.Motion.calm(SerenityLook.Motion.ease(0.3), reduceMotion), value: add.isInUse)
    .animation(SerenityLook.Motion.calm(SerenityLook.Motion.ease(0.3), reduceMotion), value: added)
    .onAppear {
      add.appState = appState
      appState.triggerICloudSync()
      added = false
      focus = .add
    }
  }

  // MARK: Adding

  private var box: some View {
    VStack(alignment: .leading, spacing: 0) {
      HStack(alignment: .top, spacing: 10) {
        SerenityIconView(.plus, size: 17).foregroundStyle(DeskLook.dim).frame(height: 22)
        DeskField(id: .add, text: $add.text, focus: $focus, placeholder: "Add a task", style: DeskText.field, lineHeight: 22, marks: add.marks, maxHeight: 132, key: { key in
          guard key == .enter else { return false }
          submit()
          return true
        })
        .frame(maxWidth: .infinity)
        Group {
          if add.isReading {
            ProgressView().controlSize(.small)
          } else if add.isInUse {
            Button(add.addTitle, action: submit).buttonStyle(DeskQuietStyle(look: .strong, height: 26, padding: 10, text: DeskText.detail)).disabled(!add.canAdd)
          } else {
            DeskIconButton(icon: .microphone, label: "Speak", size: 28, iconSize: 17, hint: "Speak, ⌥Space") { VoiceCapturePanelController.shared.show() }
          }
        }
        .frame(height: 22)
      }
      if !understood.isEmpty {
        Text(verbatim: understood).look(DeskText.detail).foregroundStyle(DeskLook.mid).lineLimit(5).fixedSize(horizontal: false, vertical: true).padding(EdgeInsets(top: 6, leading: 27, bottom: 0, trailing: 0))
      } else if added, let toast = appState.undoToast {
        HStack(spacing: 10) {
          Text(verbatim: toast.message).foregroundStyle(DeskLook.mid).lineLimit(1)
          Button("Undo") { Task { await appState.performUndo() } }.buttonStyle(DeskQuietStyle(look: .plain, height: 20, padding: 0, text: DeskText.style(13, .medium)))
        }
        .look(DeskText.detail).padding(EdgeInsets(top: 6, leading: 27, bottom: 0, trailing: 0))
      }
    }
    .padding(EdgeInsets(top: 10, leading: 12, bottom: 10, trailing: 9))
    .background(DeskLook.raised, in: RoundedRectangle(cornerRadius: 11, style: .continuous))
    .overlay(RoundedRectangle(cornerRadius: 11, style: .continuous).strokeBorder(DeskLook.ink.opacity(focus == .add ? 0.155 : 0.06), lineWidth: 1).allowsHitTesting(false))
  }

  /// What the words are taken to mean, before Return.
  private var understood: String {
    if let note = add.note { return note }
    if add.words.isEmpty || add.isJournalLine || add.isCommand { return add.isJournalLine && !add.words.isEmpty ? "For your journal" : "" }
    if add.isMany { return add.things.map(\.words).joined(separator: "\n") }
    let draft = add.draft
    let day = draft.isUndated ? "No day yet" : draft.day.map { DeskClock.day($0) } ?? "Today"
    return [day, draft.hour.map(DeskClock.full), draft.minutes.map { DeskClock.length(Double($0)) }, appState.projects.first { $0.id == draft.projectID }?.name, draft.repeats.map(DeskWords.repeats)].compactMap { $0 }.joined(separator: ", ")
  }

  private func submit() {
    guard add.canAdd else { return }
    added = false
    Task {
      _ = await add.add()
      added = !add.isInUse
      focus = .add
    }
  }

  // MARK: The day

  private func glance(_ day: DeskDay) -> some View {
    let words = day.figureWords, next = day.flow.stops.filter { ($0.end ?? 24) > day.flow.now }.prefix(3)
    return VStack(alignment: .leading, spacing: 0) {
      HStack(alignment: .firstTextBaseline, spacing: 10) {
        Text(verbatim: words.0).look(DeskText.body).foregroundStyle(DeskLook.mid).lineLimit(1)
        Spacer(minLength: 0)
        Text(verbatim: words.1).look(DeskText.style(40, .light, tracking: -0.04, figure: true)).monospacedDigit().foregroundStyle(DeskLook.ink).frame(height: 36)
      }
      if !next.isEmpty {
        VStack(spacing: 0) {
          ForEach(next) { stop in
            HStack(spacing: 10) {
              Circle().fill(stop.id == day.nextID ? DeskLook.accent : DeskLook.ink.opacity(0.24)).frame(width: 5, height: 5)
              Text(verbatim: stop.entry.title).foregroundStyle(DeskLook.ink)
              Spacer(minLength: 4)
              Text(verbatim: stop.entry.isRoughly ? "" : stop.start.map(DeskClock.short) ?? "").monospacedDigit().foregroundStyle(DeskLook.dim)
            }
            .look(DeskText.nav).lineLimit(1).frame(height: 28)
            .accessibilityElement(children: .combine)
          }
        }
        .padding(.top, 12)
      }
      Text(verbatim: rest).look(DeskText.detail).foregroundStyle(DeskLook.dim).padding(.top, 8)
    }
  }

  private var rest: String {
    let late = appState.overdueTasks.count, today = appState.todayLeft.count
    if late == 0, today == 0 { return "Nothing is waiting for you today" }
    return [today > 0 ? "\(today) to do today" : nil, late > 0 ? "\(late) late" : nil].compactMap { $0 }.joined(separator: ", ")
  }

  private func open() {
    if !NSApp.windows.contains(where: { $0.isVisible && $0.canBecomeMain }) { openWindow(id: "main") }
    NSApp.setActivationPolicy(.regular)
    NSApp.activate(ignoringOtherApps: true)
    appState.setSection(.home)
  }
}

/// Lets the menu bar number change when a meeting or the day ends: one timer, for the next of these.
@MainActor
final class MenuBarClock {
  private weak var appState: AppState?
  private(set) var timer: Timer?
  private var watching: Set<AnyCancellable> = []

  init(appState: AppState) {
    self.appState = appState
    appState.$tasks.receive(on: RunLoop.main).sink { [weak self] _ in self?.wait() }.store(in: &watching)
    // Timers stand still while the Mac sleeps.
    NSWorkspace.shared.notificationCenter.publisher(for: NSWorkspace.didWakeNotification).receive(on: RunLoop.main).sink { [weak self] _ in self?.tell() }.store(in: &watching)
  }

  private func wait() {
    timer?.invalidate()
    guard let appState else { return }
    let next = Timer(fire: appState.menuBarNextChange().addingTimeInterval(0.5), interval: 0, repeats: false) { [weak self] _ in MainActor.assumeIsolated { self?.tell() } }
    RunLoop.main.add(next, forMode: .common)
    timer = next
  }

  private func tell() {
    appState?.objectWillChange.send()
    wait()
  }
}
