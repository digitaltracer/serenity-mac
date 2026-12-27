import SwiftUI

/// The Mac's window and the iPad's screen: navigation on the left, information on one raised panel.
struct DeskFrame: View {
  @EnvironmentObject private var appState: AppState
  @StateObject private var desk = DeskModel()
  @Environment(\.accessibilityReduceMotion) private var reduceMotion

  /// Room for the window's own buttons.
  static let top: CGFloat = {
#if os(macOS)
    48
#else
    14
#endif
  }()

  var body: some View { DeskWindow(desk: desk).environmentObject(desk) }
}

/// Apart from the frame so that pictures and tests can hand in their own model.
struct DeskWindow: View {
  @ObservedObject var desk: DeskModel
  @EnvironmentObject private var appState: AppState
  @Environment(\.accessibilityReduceMotion) private var reduceMotion

  var body: some View {
    let section = appState.selectedSection ?? .home
    panel(section)
      .padding(.leading, 212)
      .overlay(alignment: .topLeading) { DeskSidebar().frame(width: 212).ignoresSafeArea(.keyboard) }
    .background(DeskLook.window)
#if os(macOS)
    .ignoresSafeArea(.container, edges: .top)
    .background(DeskKeys(desk: desk, appState: appState))
#endif
    .overlay { sheet }
    .overlay { if section == .routines { DeskGymOver(gym: desk.gym).ignoresSafeAreaOnMac() } }
    .modifier(DeskMenuLayer(desk: desk))
    .overlay { find }
    .tint(DeskLook.accent)
    .animation(SerenityLook.Motion.calm(SerenityLook.Motion.ease(0.26), reduceMotion), value: appState.isGlobalSearchPresented)
    .onChange(of: appState.openProjectID) { _, _ in if section == .projects { desk.settle() } }
    .onChange(of: section) { _, now in
      desk.closeSheet(in: appState)
      if now != .routines { (desk.gym.picking, desk.gym.target) = (nil, nil) }
      if desk.keepsOpen { desk.keepsOpen = false } else { desk.settle() }
      if now == .actionHub || now == .projects { desk.turn(to: .todo) }
    }
    .onChange(of: appState.isGlobalSearchPresented) { _, isOpen in
      desk.menu = nil
      if isOpen { desk.closeSheet(in: appState) }
      if !isOpen, desk.focus == .find { desk.focus = nil }
    }
    .onReceive(NotificationCenter.default.publisher(for: .deskVoiceRequested)) { _ in desk.closeSheet(in: appState) }
  }

  @State private var isTight = false

  private func panel(_ section: AppSection) -> some View {
    let shape = RoundedRectangle(cornerRadius: 10, style: .continuous)
    return page(section)
      .frame(maxWidth: .infinity, maxHeight: .infinity)
      .environment(\.deskIsTight, isTight)
      .onGeometryChange(for: Bool.self) { $0.size.width < 760 } action: { isTight = $0 }
      .background(DeskLook.panel)
      .clipShape(shape)
      .overlay(shape.stroke(DeskLook.hairline, lineWidth: 1).allowsHitTesting(false))
      .overlay(alignment: .bottom) { if desk.sheet(in: appState) == nil { DeskMessage().padding(.bottom, desk.picked.isEmpty ? 16 : 68) } }
      .padding(EdgeInsets(top: 8, leading: 0, bottom: 8, trailing: 8))
  }

  @ViewBuilder
  private func page(_ section: AppSection) -> some View {
    switch section {
    case .home: DeskTodayPage()
    case .routines: DeskRoutinesPage(gym: desk.gym)
    case .actionHub: DeskTasksPage()
    case .projects:
      if let project = appState.projects.first(where: { $0.id == appState.openProjectID }) { DeskProjectPage(project: project).id(project.id) } else { DeskTasksPage() }
    case .plan: DeskPlanPage()
    case .goals: DeskGoalsPage()
    case .journal: DeskJournalPage()
    case .standup: DeskStandupPage()
    case .review: DeskReviewPage()
    case .settings: DeskSettingsPage()
    case .integrations: DeskSettingsPage(part: .connections)
    default:
      NavigationStack { SectionView(section: section) }
    }
  }

  private var sheet: some View {
    let now = desk.sheet(in: appState)
    return GeometryReader { space in
      ZStack(alignment: .top) {
        if let now {
          Color.black.opacity(isDark ? 0.6 : 0.2).ignoresSafeArea().contentShape(Rectangle()).onTapGesture { desk.closeSheet(in: appState) }.accessibilityHidden(true).transition(.opacity)
          DeskSheetView(sheet: now, room: space.size.height)
            .padding(.top, 58)
            .transition(.opacity.combined(with: .offset(y: -8)).combined(with: .scale(scale: 0.985)))
          // Said here, where it can be reached; above the card when a keyboard leaves no room below.
          let isTight = space.size.height < 560
          DeskMessage().padding(isTight ? .top : .bottom, isTight ? 10 : 16).frame(maxHeight: .infinity, alignment: isTight ? .top : .bottom)
        }
      }
      .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
    }
    .ignoresSafeAreaOnMac()
    .allowsHitTesting(now != nil)
    .animation(SerenityLook.Motion.calm(SerenityLook.Motion.ease(0.26), reduceMotion), value: now)
  }

  @ViewBuilder
  private var find: some View {
    if appState.isGlobalSearchPresented {
      ZStack(alignment: .top) {
        Color.black.opacity(isDark ? 0.6 : 0.2).ignoresSafeArea().contentShape(Rectangle()).onTapGesture { appState.closeGlobalSearch() }.transition(.opacity)
        DeskFind().padding(.top, 110).ignoresSafeAreaOnMac().transition(.opacity.combined(with: .offset(y: -8)).combined(with: .scale(scale: 0.985)))
      }
    }
  }

  @Environment(\.colorScheme) private var scheme
  private var isDark: Bool { scheme == .dark }
}

/// One short message at the foot of the panel, with Undo when there is something to take back.
struct DeskMessage: View {
  @EnvironmentObject private var appState: AppState
  @Environment(\.accessibilityReduceMotion) private var reduceMotion

  var body: some View {
    let message = appState.undoToast?.message ?? appState.activeToast?.message
    ZStack {
      if let message {
        HStack(spacing: 16) {
          Text(verbatim: message).look(DeskText.body).lineLimit(1).truncationMode(.middle).frame(maxWidth: 430).fixedSize(horizontal: true, vertical: false)
          if appState.undoToast != nil {
            Button { Task { await appState.performUndo() } } label: { Text("Undo").look(DeskText.style(14, .semibold)).frame(height: 38).contentShape(Rectangle()) }
              .buttonStyle(.plain).help("⌘Z")
          }
        }
        .foregroundStyle(DeskLook.panel)
        .padding(.horizontal, 15)
        .frame(height: 38)
        .background(DeskLook.ink, in: RoundedRectangle(cornerRadius: 9, style: .continuous))
        .id(message)
        .transition(.opacity.combined(with: .offset(y: 14)))
        .onAppear { AccessibilityNotification.Announcement(appState.undoToast == nil ? message : "\(message). Undo available.").post() }
      }
    }
    .animation(SerenityLook.Motion.calm(SerenityLook.Motion.ease(0.4), reduceMotion), value: message)
  }
}

private extension View {
  /// The window's bar is part of the page on the Mac.
  @ViewBuilder
  func ignoresSafeAreaOnMac() -> some View {
#if os(macOS)
    ignoresSafeArea(.container, edges: .top)
#else
    self
#endif
  }
}

// MARK: - The sidebar

struct DeskSidebar: View {
  struct Place: Identifiable {
    let section: AppSection
    let name: String
    let icon: SerenityIcon
    var id: String { name }
  }

  static let places: [Place] = [
    Place(section: .home, name: "Today", icon: .today), Place(section: .actionHub, name: "Tasks", icon: .tasks), Place(section: .plan, name: "Plan", icon: .plan),
    Place(section: .routines, name: "Routines", icon: .routines), Place(section: .goals, name: "Goals", icon: .goals), Place(section: .journal, name: "Journal", icon: .journal),
    Place(section: .standup, name: "Stand-up", icon: .standup), Place(section: .review, name: "Review", icon: .review), Place(section: .settings, name: "Settings", icon: .settings),
  ]

  @EnvironmentObject private var appState: AppState
  @EnvironmentObject private var desk: DeskModel
  @State private var newProject: String?

  var body: some View {
    let places = Self.places
    VStack(alignment: .leading, spacing: 0) {
      DeskSideRow(icon: .find, name: "Find", note: "⌘K", isDim: true) { appState.openGlobalSearch() }.padding(.bottom, 10)
      VStack(spacing: 1) { ForEach(places.prefix(6)) { place in row(place) } }
      VStack(spacing: 1) { ForEach(places[6..<8]) { place in row(place) } }.padding(.top, 14)
      HStack {
        Text("Projects").look(DeskText.small).foregroundStyle(DeskLook.dim)
        Spacer()
        DeskIconButton(icon: .plus, label: "Add a project", size: 22, iconSize: 14) { newProject = ""; desk.focus = .project }
      }
      .padding(EdgeInsets(top: 18, leading: 9, bottom: 3, trailing: 4))
      ScrollView {
        VStack(spacing: 1) {
          ForEach(appState.projects.filter { !$0.archived }.sorted { ($0.createdAt, $0.id) < ($1.createdAt, $1.id) }) { project in
            let open = appState.tasks.filter { $0.projectId == project.id && !$0.completed && !WeeklyRecap.isCalendarEvent($0) }.count
            DeskSideRow(dot: ProjectColorCodec.color(from: project.color) ?? DeskLook.dim, name: project.name, note: open > 0 ? "\(open)" : "", isOn: appState.selectedSection == .projects && appState.openProjectID == project.id) { appState.openProject(project) }
          }
          if newProject != nil {
            DeskField(id: .project, text: Binding(get: { newProject ?? "" }, set: { newProject = $0 }), focus: $desk.focus, placeholder: "Name it", style: DeskText.nav, lineHeight: 18, maxHeight: 18, key: nameProject)
              .padding(.leading, 37).padding(.trailing, 9).frame(height: 32)
              .background(DeskLook.selected, in: RoundedRectangle(cornerRadius: 8, style: .continuous))
              .onChange(of: desk.focus) { old, now in if old == .project, now != .project { newProject = nil } }
          }
        }
      }
      .scrollIndicators(.never)
      .scrollBounceBehavior(.basedOnSize)
      Spacer(minLength: 8)
#if os(iOS)
      // The Mac has its Help menu.
      DeskSideRow(symbol: "questionmark.circle", name: "Help") { appState.openHelpCenter() }
#endif
      row(places[8])
    }
    .padding(EdgeInsets(top: DeskFrame.top, leading: 12, bottom: 10, trailing: 10))
  }

  private func row(_ place: Place) -> some View {
    let isOn = appState.selectedSection == place.section || (place.section == .settings && appState.selectedSection == .integrations)
    return DeskSideRow(icon: place.icon, name: place.name, isOn: isOn) {
      if place.section == .routines { desk.gym.toRoutines(appState) }
      appState.setSection(place.section)
    }
  }

  private func nameProject(_ key: DeskFieldKey) -> Bool {
    switch key {
    case .enter:
      let name = (newProject ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
      newProject = nil
      desk.focus = nil
      if !name.isEmpty { Task { await appState.deskAddProject(named: name) } }
    case .escape:
      newProject = nil
      desk.focus = nil
    default: return false
    }
    return true
  }
}

private struct DeskSideRow: View {
  var icon: SerenityIcon?
  var symbol: String?
  var dot: Color?
  let name: String
  var note = ""
  var isOn = false
  var isDim = false
  let open: () -> Void
  @State private var isOver = false

  init(icon: SerenityIcon? = nil, symbol: String? = nil, dot: Color? = nil, name: String, note: String = "", isOn: Bool = false, isDim: Bool = false, open: @escaping () -> Void) {
    self.icon = icon
    self.symbol = symbol
    self.dot = dot
    self.name = name
    self.note = note
    self.isOn = isOn
    self.isDim = isDim
    self.open = open
  }

  var body: some View {
    Button(action: open) {
      HStack(spacing: 10) {
        Group {
          if let icon { SerenityIconView(icon, size: 18, line: 1.5) } else if let symbol { Image(systemName: symbol).font(.system(size: 14)) } else { Circle().fill(dot ?? .clear).frame(width: 8, height: 8) }
        }
        .frame(width: 18)
        Text(verbatim: name).look(DeskText.style(13.5, isOn ? .medium : .regular)).frame(maxWidth: .infinity, alignment: .leading)
        if !note.isEmpty { Text(verbatim: note).look(DeskText.nav).monospacedDigit().foregroundStyle(DeskLook.dim) }
      }
      .lineLimit(1)
      .foregroundStyle(isOn || isOver ? DeskLook.ink : isDim ? DeskLook.dim : DeskLook.mid)
      .padding(.horizontal, 9)
      .frame(height: 32)
      .background(isOn ? DeskLook.selected : isOver ? DeskLook.hover : .clear, in: RoundedRectangle(cornerRadius: 8, style: .continuous))
      .contentShape(Rectangle())
    }
    .buttonStyle(.plain)
    .deskHover($isOver)
    .animation(.easeOut(duration: 0.12), value: isOver)
    .accessibilityAddTraits(isOn ? .isSelected : [])
  }
}

#if os(macOS)
import AppKit

/// The window's own bar gives way to the page: only its three buttons stay, a little lower than usual.
enum DeskWindowChrome {
  static func apply(to window: NSWindow) {
    window.titleVisibility = .hidden
    window.titlebarAppearsTransparent = true
    window.titlebarSeparatorStyle = .none
    if window.toolbar == nil {
      let bar = NSToolbar(identifier: "serenity.desk")
      bar.showsBaselineSeparator = false
      window.toolbar = bar
    }
    window.toolbarStyle = .unified
  }
}
#endif
