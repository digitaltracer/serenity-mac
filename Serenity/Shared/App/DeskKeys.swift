import SwiftUI

/// A key as the page understands it.
struct DeskPress: Equatable {
  enum Key: Equatable { case up, down, enter, space, delete, escape, number(Int), letter(String) }
  var key: Key
  var command = false
  var shift = false
  var option = false
}

extension DeskModel {
  /// Answers true when the key was used. Letters without Command always belong to typing.
  func press(_ press: DeskPress, in appState: AppState, isTyping: Bool) -> Bool {
    if appState.isGlobalSearchPresented {
      guard press.key == .escape else { return false }
      appState.closeGlobalSearch()
      return true
    }
    if sheet(in: appState) != nil {
      // The page underneath rests.
      if press.command, press.key == .letter("z"), !press.shift, !isTyping, appState.undoToast != nil {
        Task { await appState.performUndo() }
        return true
      }
      if case .number(let number) = press.key, menu == nil, !isTyping {
        numbers.send(number)
        return true
      }
      guard press.key == .escape else { return press.command && press.key == .letter("j") }
      if menu != nil { menu = nil } else { closeSheet(in: appState) }
      return true
    }
    if press.key == .escape { return escape(in: appState) }

    let section = appState.selectedSection ?? .home, hasBox = [.home, .actionHub, .projects, .journal].contains(section), hasRows = hasBox || section == .goals
    if press.command {
      switch press.key {
      case .letter("j") where !press.shift:
        // Tasks, projects and Journal have the box too, and nothing beside it.
        if section == .home || !hasBox {
          if section != .home {
            // Turning the page lets go of the cursor, unless it was asked for.
            settle()
            keepsOpen = true
          }
          appState.setSection(.home)
          turn(to: tab == .journal ? .todo : .journal)
        }
        focus = .add
        return true
      case .letter("z") where !press.shift && !isTyping && appState.undoToast != nil:
        Task { await appState.performUndo() }
        return true
      case .enter where hasRows && focus != .add:
        guard case .task(let id) = selected, let task = appState.task(id), !task.completed, !WeeklyRecap.isCalendarEvent(task) else { return false }
        close()
        Task { if let block = appState.activeFocusBlock { await appState.finishFocusBlock(id: block.id) } else { await appState.deskFocus(id); appState.setSection(.home) } }
        return true
      default: return false
      }
    }
    guard hasRows, !press.option, !isTyping else { return false }
    switch press.key {
    case .up: step(-1, toBox: hasBox)
    case .down: step(1)
    case .enter:
      guard let selected else { return false }
      if open != nil { close() } else if case .workout(let id) = selected { appState.openRoutine(id) } else { show(selected) }
    case .space:
      guard open == nil else { return false }
      switch selected {
      case .task(let id):
        guard let task = appState.task(id), !WeeklyRecap.isCalendarEvent(task) else { return false }
        stepAside(from: .task(id))
        tick(id, in: appState)
      case .workout(let id): Task { await appState.deskLog(id) }
      default: return false
      }
    case .delete:
      guard open == nil, let row = selected else { return false }
      switch row {
      case .task(let id):
        guard let task = appState.task(id), !WeeklyRecap.isCalendarEvent(task) else { return false }
        stepAside(from: row)
        delete(id, in: appState)
      case .entry(let id):
        stepAside(from: row)
        Task { await appState.deskDeleteEntry(id) }
      case .goal(let id):
        stepAside(from: row)
        Task { await appState.deskDeleteGoal(id) }
      default: return false
      }
    default: return false
    }
    return true
  }

  /// Lets go of one thing at a time, the innermost first.
  private func escape(in appState: AppState) -> Bool {
    if add.voice != .off {
      add.hush()
      focus = .add
    } else if menu != nil {
      menu = nil
    } else if drag != nil {
      drag = nil
    } else if !picked.isEmpty {
      picked = []
    } else if renames != nil {
      renames = nil
      focus = nil
    } else if focus == .wanted, !wanted.isEmpty {
      wanted = ""
    } else if appState.selectedSection == .routines, gym.escape() {
      return true
    } else if open != nil {
      withAnimation(SerenityLook.Motion.ease(0.3)) { close() }
    } else if focus == .add, !add.photos.isEmpty || add.isMany {
      add.clear()
    } else if focus != nil {
      focus = nil
    } else if selected != nil {
      selected = nil
    } else {
      return false
    }
    return true
  }
}

#if os(macOS)
import AppKit

/// Listens for keys meant for this window, before the menus and fields see them.
struct DeskKeys: NSViewRepresentable {
  let desk: DeskModel
  let appState: AppState

  func makeNSView(context: Context) -> Listener { Listener(desk: desk, appState: appState) }
  func updateNSView(_ view: Listener, context: Context) {}

  final class Listener: NSView {
    private let desk: DeskModel
    private weak var appState: AppState?
    private var monitor: Any?

    init(desk: DeskModel, appState: AppState) {
      self.desk = desk
      self.appState = appState
      super.init(frame: .zero)
    }

    @available(*, unavailable) required init?(coder: NSCoder) { fatalError() }

    override var acceptsFirstResponder: Bool { true }

    override func viewDidMoveToWindow() {
      super.viewDidMoveToWindow()
      if let window {
        DeskWindowChrome.apply(to: window)
        window.initialFirstResponder = self
      }
      if let monitor { NSEvent.removeMonitor(monitor) }
      monitor = window == nil ? nil : NSEvent.addLocalMonitorForEvents(matching: .keyDown) { [weak self] event in
        self?.takes(event) == true ? nil : event
      }
    }

    deinit { if let monitor { NSEvent.removeMonitor(monitor) } }

    private func takes(_ event: NSEvent) -> Bool {
      guard let appState, let window, event.window === window, window.attachedSheet == nil, let press = DeskPress(event) else { return false }
      let text = window.firstResponder as? NSTextView
      // Half a word in another script still belongs to the keyboard.
      if text?.hasMarkedText() == true { return false }
      return desk.press(press, in: appState, isTyping: text != nil)
    }
  }
}

extension DeskPress {
  init?(_ event: NSEvent) {
    let key: Key? = switch event.keyCode {
    case 126: .up
    case 125: .down
    case 36, 76: .enter
    case 49: .space
    case 51, 117: .delete
    case 53: .escape
    default: event.modifierFlags.isDisjoint(with: [.command, .option, .control]) ? event.charactersIgnoringModifiers.flatMap(Int.init).map { .number($0) } : event.modifierFlags.contains(.command) ? event.charactersIgnoringModifiers.map { .letter($0.lowercased()) } : nil
    }
    guard let key else { return nil }
    self.init(key: key, command: event.modifierFlags.contains(.command), shift: event.modifierFlags.contains(.shift), option: event.modifierFlags.contains(.option))
  }
}
#endif
