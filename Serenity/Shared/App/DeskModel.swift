import Combine
import SwiftUI

/// What is open, chosen and being typed in on the Mac's pages.
@MainActor
final class DeskModel: ObservableObject {
  enum Tab: String, CaseIterable {
    case todo, journal, routines, goals

    var title: String {
      switch self {
      case .todo: "To do"
      case .journal: "Journal"
      case .routines: "Routines"
      case .goals: "Goals"
      }
    }
  }

  enum Fold: Hashable { case tomorrow, done, someday, earlier, finished }

  /// What the Tasks page shows.
  enum Shelf: String { case open, late, noDay, done }

  /// Written on the Journal page and not saved yet.
  var unsaved = ""

  /// A row as the arrow keys meet it.
  enum Row: Hashable {
    case task(String), workout(String), block(String), entry(String), decision(String), goal(String)
  }

  struct Drag: Equatable {
    let id: String
    let title: String
    var place: CGPoint
    /// The row it would go in front of; nil puts it last.
    var before: String?
  }

  @Published var tab = Tab.todo
  @Published var open: Row?
  @Published var selected: Row?
  @Published var focus: DeskFieldID?
  @Published var folds: Set<Fold> = []
  @Published var menu: DeskMenu?
  /// Ticked a moment ago, still on its way out.
  @Published var ticking: Set<String> = []
  @Published var comments: String?
  @Published var drag: Drag?
  /// The row just added, which comes from the field and not from nowhere.
  @Published var landed: Row?
  @Published var showsQuiet = false
  /// What floats over the page.
  @Published var sheet: DeskSheet?
  @Published var shelf = Shelf.open
  /// Tasks of one project only.
  @Published var only: String?
  @Published var wanted = ""
  /// The seven days Plan shows; 0 starts today.
  @Published var week = 0
  /// Several tasks chosen to be changed at once.
  @Published var picked: Set<String> = []
  /// The project whose name is being changed.
  @Published var renames: String?
  /// Asks the page to bring a row into sight.
  @Published var reveal: Row?

  let hot = DeskHot()
  let add = DeskAddModel()
  /// Number keys, for the sheet that is open.
  let numbers = PassthroughSubject<Int, Never>()
  let gym = DeskGymModel()

  /// The page that is about to show was asked for with something open on it.
  var keepsOpen = false

  /// The rows of the page in the order they stand, for the arrow keys.
  var rows: [Row] = []
  /// Tasks that can be put in another order, as they stand.
  var loose: [String] = []
  var frames: [Row: CGRect] = [:]

  func turn(to next: Tab) {
    guard next != tab else { return }
    tab = next
    settle()
    add.clear()
  }

  /// Nothing open, chosen or typed.
  func settle() {
    open = nil
    selected = nil
    menu = nil
    focus = nil
    picked = []
    renames = nil
  }

  /// Opens a row on another page, which would otherwise begin with nothing open.
  func go(to section: AppSection, in appState: AppState, then show: () -> Void) {
    keepsOpen = appState.selectedSection != section
    if section == .home || section == .actionHub { tab = .todo }
    appState.setSection(section)
    settle()
    show()
  }

  /// Tasks shows everything again.
  func showAll() {
    shelf = .open
    only = nil
    wanted = ""
  }

  func pick(_ id: String) {
    if open != nil { close() }
    if picked.contains(id) { picked.remove(id) } else { picked.insert(id) }
  }

  func show(_ row: Row) {
    guard open != row else { return }
    menu = nil
    open = row
    selected = row
#if os(macOS)
    switch row {
    case .task(let id): focus = .title(id)
    case .entry(let id): focus = .entry(id)
    default: focus = nil
    }
#else
    // On the iPad the keyboard would cover half of what was opened.
    focus = nil
#endif
    reveal = row
  }

  func close() {
    menu = nil
    focus = nil
    open = nil
  }

  /// `toBox`: going up from the first row lands in the add box, where the page has one.
  func step(_ by: Int, toBox: Bool = true) {
    let at = selected.flatMap { rows.firstIndex(of: $0) }
    if by < 0, at ?? 0 == 0 {
      selected = nil
      if toBox, tab == .todo || tab == .journal || add.isJournal { focus = .add }
      return
    }
    guard !rows.isEmpty else { return }
    open = nil
    focus = nil
    let next = rows[min(max((at ?? -1) + by, 0), rows.count - 1)]
    selected = next
    reveal = next
  }

  /// The row to stand on once this one is gone.
  func stepAside(from row: Row) {
    guard selected == row, let at = rows.firstIndex(of: row) else { return }
    selected = at + 1 < rows.count ? rows[at + 1] : at > 0 ? rows[at - 1] : nil
  }

  /// Shows the tick for a moment before the row leaves.
  func tick(_ id: String, in appState: AppState, calm: Bool = false) {
    guard !ticking.contains(id), let task = appState.task(id) else { return }
    if case .task(id) = open { close() }
    Task {
      if !task.completed {
        ticking.insert(id)
        if !calm { try? await Task.sleep(for: .milliseconds(420)) }
      }
      await appState.deskTick(id)
      ticking.remove(id)
    }
  }

  func delete(_ id: String, in appState: AppState) {
    if open == .task(id) { close() }
    Task { await appState.deskDelete(id) }
  }
}

/// The row or block under the pointer. Kept apart so that moving the pointer never redraws the page.
@MainActor
final class DeskHot: ObservableObject {
  @Published var id: String?

  func over(_ id: String, _ isOver: Bool) {
    if isOver { self.id = id } else if self.id == id { self.id = nil }
  }
}
