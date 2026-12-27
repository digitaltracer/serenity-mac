import SwiftUI

/// Settings: its parts on the left, one of them on the right.
struct DeskSettingsPage: View {
  enum Part: String, CaseIterable, Identifiable {
    case look, reminders, ai, connections, claude, costs, lock, data
    var id: String { rawValue }

    static var shown: [Part] {
#if os(macOS)
      allCases
#else
      allCases.filter { $0 != .claude }
#endif
    }

    var name: String {
      switch self {
      case .look: "Appearance"
      case .reminders: "Reminders"
      case .ai: "AI"
      case .connections: "Connections"
      case .claude: "Claude"
      case .costs: "Costs"
      case .lock: "App lock"
      case .data: "Data"
      }
    }

    /// Other words somebody may look for it by.
    var alsoCalled: String {
      switch self {
      case .look: "theme dark light day hours"
      case .reminders: "notifications nudges quiet hours"
      case .ai: "provider key voice openai anthropic gemini"
      case .connections: "google calendar github slack icloud integrations"
      case .claude: "claude desktop code"
      case .costs: "prices spending"
      case .lock: "password touch id"
      case .data: "backup export database"
      }
    }

    /// Nil for Connections, which is a section of its own to links.
    var tab: SettingsTab? {
      switch self {
      case .look: .appearance
      case .reminders: .nudges
      case .ai: .aiProvider
      case .connections: nil
      case .claude: .claude
      case .costs: .costCenter
      case .lock: .appLock
      case .data: .database
      }
    }

    /// Links and other pages still ask for the old tabs.
    init(_ tab: SettingsTab) {
      self = switch tab {
      case .appearance: .look
      case .nudges: .reminders
      case .aiProvider: .ai
      case .costCenter: .costs
      case .appLock: .lock
      case .claude: .claude
      case .backend, .auth, .database, .diagnostics: .data
      }
    }
  }

  @EnvironmentObject private var appState: AppState
  @EnvironmentObject private var desk: DeskModel
  @Environment(\.accessibilityReduceMotion) private var reduceMotion
  @State private var part: Part
  @State private var partHeight: CGFloat = 0
  private static let navHeight = CGFloat(Part.shown.count * 33)

  init(part: Part = .look) { _part = State(initialValue: part) }

  var body: some View {
    DeskPlainPage {
      DeskHeader(title: "Settings", line: "Your theme, your day and your reminders are the same on your iPhone", figureLine: "", figure: "") { EmptyView() }
      HStack(alignment: .top, spacing: 40) {
        let room = max(0, partHeight - Self.navHeight)
        VStack(spacing: 1) { ForEach(Part.shown) { one in DeskPartRow(name: one.name, isOn: one == part, isTroubled: one == .data && storage != .unknown && !storage.isAvailable) { turn(to: one) } } }
          .frame(width: 150)
          .visualEffect { content, space in content.offset(y: min(max(0, 12 - space.frame(in: .named(DeskPage.space)).minY), room)) }
        VStack(alignment: .leading, spacing: 0) {
          switch part {
          case .look: DeskLookSettings()
          case .reminders: DeskReminderSettings()
          case .ai: DeskAISettings()
          case .connections: DeskConnectionSettings()
          case .claude:
#if os(macOS)
            DeskClaudeSettings()
#endif
          case .costs: DeskCostSettings()
          case .lock: DeskLockSettings()
          case .data: DeskDataSettings()
          }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .id(part)
        .transition(.opacity.combined(with: .offset(y: 8)))
        .onGeometryChange(for: CGFloat.self) { $0.size.height } action: { partHeight = $0 }
      }
      .padding(EdgeInsets(top: 26, leading: -9, bottom: 0, trailing: 0))
    }
    .task {
      await appState.refreshActiveBackendValidation()
      await appState.refreshAIWorkflows()
      await appState.refreshCoreWorkflowData()
    }
    .onAppear(perform: take)
    .onChange(of: appState.pendingSettingsTab) { _, _ in take() }
  }

  private var storage: BackendProfileValidationState { appState.validationState(for: appState.settings.backendProfile) }

  private func turn(to next: Part) {
    desk.menu = nil
    desk.focus = nil
    withAnimation(SerenityLook.Motion.calm(SerenityLook.Motion.ease(0.36), reduceMotion)) { part = next }
  }

  private func take() {
    guard let tab = appState.pendingSettingsTab else { return }
    part = Part(tab)
    appState.pendingSettingsTab = nil
  }
}

private struct DeskPartRow: View {
  let name: String
  let isOn: Bool
  let isTroubled: Bool
  let choose: () -> Void
  @State private var isOver = false

  var body: some View {
    Button(action: choose) {
      HStack {
        Text(verbatim: name).look(DeskText.body)
        Spacer(minLength: 4)
        if isTroubled { Circle().fill(DeskLook.accent).frame(width: 6, height: 6).accessibilityLabel("Needs a look") }
      }
      .foregroundStyle(isOn || isOver ? DeskLook.ink : DeskLook.mid)
      .padding(.horizontal, 9).frame(height: 32)
      .background(isOn ? DeskLook.pressed : .clear, in: RoundedRectangle(cornerRadius: 8, style: .continuous))
      .contentShape(Rectangle())
    }
    .buttonStyle(.plain)
    .deskHover($isOver)
    .accessibilityAddTraits(isOn ? .isSelected : [])
  }
}

// MARK: - The parts every setting is made of

/// A setting: what it is, a line about it, and its control at the right.
struct DeskSettingRow<Control: View>: View {
  let title: String
  var note: String?
  var isProblem = false
  var isFirst = false
  @ViewBuilder let control: () -> Control

  var body: some View {
    HStack(spacing: 14) {
      VStack(alignment: .leading, spacing: 1) {
        Text(verbatim: title).look(DeskText.row).foregroundStyle(DeskLook.ink)
        if let note, !note.isEmpty { Text(verbatim: note).look(DeskText.detail).lineSpacing(2).foregroundStyle(isProblem ? DeskLook.late : DeskLook.dim) }
      }
      .fixedSize(horizontal: false, vertical: true)
      .frame(maxWidth: .infinity, alignment: .leading)
      .accessibilityElement(children: .combine)
      control()
    }
    .padding(.vertical, 8)
    .frame(minHeight: 54)
    .overlay(alignment: .top) { if !isFirst { DeskLook.hairline.frame(height: 1) } }
  }
}

struct DeskSettingSwitch: View {
  let title: String
  var note: String?
  var isFirst = false
  @Binding var isOn: Bool
  /// When it happens, for those with a time.
  var time: Binding<ClockTime>?

  var body: some View {
    DeskSettingRow(title: title, note: note, isFirst: isFirst) {
      if let time, isOn { DeskTimeChip(name: "\(title) at", time: time) }
      DeskSwitch(name: title, isOn: isOn) { isOn = $0 }
    }
  }
}

/// One of a list, shown as a chip that opens it.
struct DeskPick<Value: Hashable>: View {
  let name: String
  let choices: [(title: String, value: Value)]
  let selected: Value
  var width: CGFloat = 212
  let choose: (Value) -> Void
  @EnvironmentObject private var desk: DeskModel

  var body: some View {
    DeskChip(id: "pick-\(name)", text: choices.first { $0.value == selected }?.title ?? "Choose", width: width) {
      DeskLongMenu(count: choices.count, start: choices.firstIndex { $0.value == selected }) { i in
        DeskMenuRow(title: choices[i].title, isChosen: choices[i].value == selected) {
          desk.menu = nil
          choose(choices[i].value)
        }
      }
    }
    .accessibilityLabel("\(name), \(choices.first { $0.value == selected }?.title ?? "")")
  }
}

/// A menu that scrolls when it is long, beginning at what is chosen.
private struct DeskLongMenu<Row: View>: View {
  let count: Int
  let start: Int?
  @ViewBuilder let row: (Int) -> Row

  var body: some View {
    if count <= 9 {
      VStack(spacing: 0) { ForEach(0..<count, id: \.self) { row($0) } }
    } else {
      ScrollViewReader { scroller in
        ScrollView { LazyVStack(spacing: 0) { ForEach(0..<count, id: \.self) { i in row(i).id(i) } } }
          .scrollIndicators(.never)
          .frame(height: 285)
          .onAppear { if let start { scroller.scrollTo(start, anchor: .center) } }
      }
    }
  }
}

struct DeskTimeChip: View {
  let name: String
  @Binding var time: ClockTime

  var body: some View {
    let minutes = time.hour * 60 + time.minute
    // Every quarter of an hour, and the exact time when it was set on another device.
    let all = Array(Set(stride(from: 0, to: 1440, by: 15)).union([minutes])).sorted()
    DeskPick(name: name, choices: all.map { (DeskClock.full(Double($0) / 60), $0) }, selected: minutes, width: 140) { time = ClockTime(hour: $0 / 60, minute: $0 % 60) }
  }
}

/// A field for something secret.
struct DeskSecretField: View {
  let placeholder: String
  @Binding var text: String

  var body: some View {
    SecureField("", text: $text, prompt: Text(verbatim: placeholder).foregroundStyle(DeskLook.dim))
      .textFieldStyle(.plain)
      .look(DeskText.body)
      .foregroundStyle(DeskLook.ink)
      .padding(.horizontal, 11).frame(height: 32)
      .overlay(RoundedRectangle(cornerRadius: 8, style: .continuous).strokeBorder(DeskLook.ink.opacity(0.15), lineWidth: 1).allowsHitTesting(false))
      .accessibilityLabel(placeholder)
  }
}

/// A line that shows more under it.
struct DeskMore<Content: View>: View {
  let title: String
  var note = ""
  @State var isOpen = false
  @ViewBuilder let content: () -> Content
  @Environment(\.accessibilityReduceMotion) private var reduceMotion

  var body: some View {
    VStack(alignment: .leading, spacing: 0) {
      Button { withAnimation(SerenityLook.Motion.calm(SerenityLook.Motion.ease(0.3), reduceMotion)) { isOpen.toggle() } } label: {
        HStack(spacing: 6) {
          Text(verbatim: title)
          SerenityIconView(.down, size: 15).rotationEffect(.degrees(isOpen ? 0 : -90))
          Spacer(minLength: 8)
          Text(verbatim: note)
        }
      }
      .buttonStyle(DeskQuietStyle(look: .faint, height: 44, padding: 0))
      .accessibilityValue(isOpen ? "Open" : "Closed")
      if isOpen { content().transition(.opacity) }
    }
  }
}

/// What belongs to the row above it.
struct DeskInset<Content: View>: View {
  @ViewBuilder let content: () -> Content
  var body: some View {
    VStack(alignment: .leading, spacing: 0) { content() }
      .padding(.horizontal, 14).padding(.vertical, 2)
      .background(DeskLook.raised, in: RoundedRectangle(cornerRadius: 10, style: .continuous))
      .padding(.bottom, 10)
  }
}

/// A button as wide as its words, with a thin edge, as settings use them.
struct DeskEdgeStyle: ButtonStyle {
  func makeBody(configuration: Configuration) -> some View { Shape(configuration: configuration) }

  private struct Shape: View {
    let configuration: Configuration
    @State private var isOver = false
    @Environment(\.isEnabled) private var isEnabled

    var body: some View {
      configuration.label.look(DeskText.detail).lineLimit(1).fixedSize().foregroundStyle(DeskLook.ink)
        .padding(.horizontal, 10).frame(height: 28)
        .background(isOver && isEnabled ? DeskLook.pressed : .clear, in: RoundedRectangle(cornerRadius: 7, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: 7, style: .continuous).strokeBorder(DeskLook.hairline, lineWidth: 1))
        .contentShape(Rectangle())
        .opacity(isEnabled ? (configuration.isPressed ? 0.7 : 1) : 0.4)
        .deskHover($isOver)
    }
  }
}

struct DeskSettingNote: View {
  let text: String
  var isProblem = false
  init(_ text: String, isProblem: Bool = false) {
    self.text = text
    self.isProblem = isProblem
  }
  var body: some View {
    Text(verbatim: text).look(DeskText.detail).lineSpacing(3).foregroundStyle(isProblem ? DeskLook.late : DeskLook.dim).fixedSize(horizontal: false, vertical: true)
  }
}

// MARK: - Appearance

private struct DeskLookSettings: View {
  @EnvironmentObject private var appState: AppState

  var body: some View {
    DeskHeading("Theme", top: 4)
    HStack(spacing: 12) {
      ForEach(AppThemePreference.allCases) { theme in DeskThemeCard(theme: theme, isOn: appState.themePreference == theme) { appState.setThemePreference(theme) } }
    }
    DeskHeading("Your day")
    DeskSettingRow(title: "Starts at", note: "Plan puts nothing before this", isFirst: true) { hour(.start) }
    DeskSettingRow(title: "Ends at", note: "And nothing after this") { hour(.end) }
    VStack(alignment: .leading, spacing: 5) {
      ForEach(Array(appState.dayHours.summary().enumerated()), id: \.offset) { _, line in
        HStack(alignment: .firstTextBaseline, spacing: 14) {
          Text(verbatim: line.when).foregroundStyle(DeskLook.mid).frame(width: 150, alignment: .leading)
          Text(verbatim: line.what).foregroundStyle(DeskLook.dim).fixedSize(horizontal: false, vertical: true)
        }
        .look(DeskText.detail)
        .accessibilityElement(children: .combine)
      }
    }
    .padding(.top, 10)
    DeskHeading("With thanks to")
    ForEach([
      (ExerciseLibrary.dataCredit, ExerciseLibrary.dataLicenceURL),
      (ExerciseLibrary.credit, ExerciseLibrary.licenceURL),
      (ExerciseLibrary.muscleMapCredit, ExerciseLibrary.muscleMapLicenceURL),
    ], id: \.0) { line, url in
      Link(destination: url) { Text("\(line) \(Text("Licence").underline())").look(DeskText.detail).lineSpacing(2).foregroundStyle(DeskLook.dim).multilineTextAlignment(.leading).frame(maxWidth: .infinity, alignment: .leading) }
        .buttonStyle(.plain).padding(.vertical, 4)
    }
  }

  private func hour(_ edge: DayHours.Edge) -> some View {
    DeskTimeChip(name: edge == .start ? "The day starts at" : "The day ends at", time: Binding(
      get: { edge == .start ? appState.dayHours.start : appState.dayHours.end },
      set: { picked in appState.setDayHours(DayHours.corrected(start: edge == .start ? picked : appState.dayHours.start, end: edge == .end ? picked : appState.dayHours.end, editing: edge)) }
    ))
  }
}

/// The window in small, in the theme's own colours.
private struct DeskThemeCard: View {
  let theme: AppThemePreference
  let isOn: Bool
  let choose: () -> Void

  private typealias Tones = (panel: UInt32, window: UInt32, line: UInt32)

  var body: some View {
    let shape = RoundedRectangle(cornerRadius: 11, style: .continuous)
    Button(action: choose) {
      VStack(spacing: 8) {
        ZStack {
          switch theme {
          case .light: page((0xFFFFFF, 0xEBEBED, 0xC9C9CD))
          case .dark: page((0x151922, 0x0A0C11, 0x434B62))
          case .trueBlack: page((0x0F0F11, 0x000000, 0x3B3B40))
          case .system:
            page((0x0F0F11, 0x000000, 0x3B3B40))
            page((0xFFFFFF, 0xEBEBED, 0xC9C9CD)).mask { DeskSlant() }
          }
        }
        .frame(height: 84)
        .clipShape(shape)
        .overlay(shape.strokeBorder(Color.gray.opacity(0.4), lineWidth: 1))
        .overlay { if isOn { RoundedRectangle(cornerRadius: 14, style: .continuous).stroke(DeskLook.ink, lineWidth: 1.5).padding(-3) } }
        Text(verbatim: theme.title).look(DeskText.detail).foregroundStyle(isOn ? DeskLook.ink : DeskLook.mid)
      }
      .contentShape(Rectangle())
    }
    .buttonStyle(.plain)
    .accessibilityElement(children: .combine)
    .accessibilityAddTraits(isOn ? [.isButton, .isSelected] : .isButton)
  }

  private func page(_ tones: Tones) -> some View {
    func colour(_ hex: UInt32) -> Color { Color(red: Double(hex >> 16 & 255) / 255, green: Double(hex >> 8 & 255) / 255, blue: Double(hex & 255) / 255) }
    return HStack(spacing: 0) {
      colour(tones.window).frame(width: 30)
      GeometryReader { space in
        VStack(alignment: .leading, spacing: 6) {
          Capsule().fill(colour(0xE8703F)).frame(width: space.size.width * 0.46, height: 4)
          Capsule().fill(colour(tones.line)).frame(height: 4)
          Capsule().fill(colour(tones.line)).frame(width: space.size.width * 0.7, height: 4)
        }
        .frame(maxHeight: .infinity)
      }
      .padding(EdgeInsets(top: 0, leading: 14, bottom: 0, trailing: 16))
      .background(colour(tones.panel))
    }
  }
}

private struct DeskSlant: Shape {
  func path(in rect: CGRect) -> Path {
    Path { path in
      path.move(to: .zero)
      path.addLine(to: CGPoint(x: rect.width * 0.6, y: 0))
      path.addLine(to: CGPoint(x: rect.width * 0.42, y: rect.height))
      path.addLine(to: CGPoint(x: 0, y: rect.height))
    }
  }
}

// MARK: - Reminders

private struct DeskReminderSettings: View {
  @EnvironmentObject private var appState: AppState
  @Environment(\.accessibilityReduceMotion) private var reduceMotion
#if os(macOS)
  @ObservedObject private var login = LoginItem.shared
  @State private var offersLogin = false
  private let device = "this Mac"
#else
  private let device = "this iPad"
#endif

  var body: some View {
    VStack(alignment: .leading, spacing: 0) {
      if appState.notificationsDenied, appState.showNudgesOnThisDevice || appState.notificationsEnabled {
        DeskSettingNote("Notifications are turned off for Serenity, so none of these arrive. Allow them in System Settings, Notifications.", isProblem: true).padding(.bottom, 14)
      }
      DeskHeading("When a task is due", top: 4)
      DeskSettingSwitch(title: "Remind me", note: "Tasks without a time remind you at 9 in the morning", isFirst: true, isOn: Binding(get: { appState.notificationsEnabled }, set: { on in Task { await appState.setNotificationsEnabled(on) } }))
      if appState.notificationsEnabled {
        DeskSettingRow(title: "How early") { DeskPick(name: "How early", choices: SettingsWords.leads, selected: appState.notificationLeadMinutes) { appState.setNotificationLeadMinutes($0) } }
      }
      DeskHeading("Nudges")
      DeskSettingSwitch(title: "On \(device)", note: "Turn this off on one device, so that a nudge does not arrive on both. The choices below are the same everywhere", isFirst: true, isOn: Binding(get: { appState.showNudgesOnThisDevice }, set: { appState.setShowNudgesOnThisDevice($0) }))
#if os(macOS)
      DeskSettingSwitch(title: "Keep running after login", note: "Starts with your Mac and stays in the menu bar, so reminders arrive when the window is closed", isOn: Binding(get: { login.isOn }, set: { login.set($0) }))
      if login.state == .needsApproval || login.lastError != nil {
        HStack(spacing: 8) {
          DeskSettingNote(login.lastError ?? "Allow Serenity in System Settings, General, Login Items to finish this.", isProblem: true)
          if login.state == .needsApproval { Button("Open Login Items") { login.openSystemSettings() }.buttonStyle(DeskEdgeStyle()) }
        }
        .padding(.bottom, 10)
      }
#endif
      if appState.showNudgesOnThisDevice { nudges.transition(.opacity) }
    }
    .animation(SerenityLook.Motion.calm(SerenityLook.Motion.ease(0.36), reduceMotion), value: appState.showNudgesOnThisDevice)
    .animation(SerenityLook.Motion.calm(SerenityLook.Motion.ease(0.36), reduceMotion), value: appState.notificationsEnabled)
    .task { await appState.requestNudgePermissionIfNeeded() }
#if os(macOS)
    .onAppear { login.refresh() }
    .alert("Keep Serenity running at login?", isPresented: $offersLogin) {
      Button("Turn on") { login.set(true) }
      Button("Not now", role: .cancel) {}
    } message: { Text("This Mac prepares it. With Serenity running at login, it is ready even when no window is open.") }
#endif
  }

  @ViewBuilder
  private var nudges: some View {
    DeskHeading("Your day")
    DeskSettingSwitch(title: "Morning brief", note: "Meetings, what is due, and a free window for focus", isFirst: true, isOn: to(\.morningBrief.enabled), time: to(\.morningBrief.time))
    DeskSettingSwitch(title: "Routines at risk", note: "Only when a routine would miss its week", isOn: to(\.routinesAtRisk))
    DeskSettingSwitch(title: "Close the day", note: "What is left, with one tap to move it to tomorrow", isOn: to(\.eveningShutdown.enabled), time: to(\.eveningShutdown.time))
    DeskSettingSwitch(title: "Journal", note: "If you have not written. Opens an empty page. It never writes for you", isOn: to(\.journal.enabled), time: to(\.journal.time))
    DeskHeading("Work")
    DeskSettingSwitch(title: "Plan my day", note: "Focus that fits between meetings, for you to book", isFirst: true, isOn: to(\.planDay.enabled), time: to(\.planDay.time))
    DeskSettingSwitch(title: "Follow up after meetings", note: "Asks what came out of one with other people", isOn: to(\.meetingFollowUps))
    DeskSettingSwitch(title: "Stand-up is ready", note: "15 minutes before your first meeting", isOn: prepared(\.standupReady))
    DeskSettingSwitch(title: "Suggested tasks", note: "From Slack and GitHub, for you to add or dismiss", isOn: prepared(\.suggestedTasks))
    DeskSettingSwitch(title: "Things that keep slipping", note: "A task moved three times, or a goal falling behind", isOn: to(\.slipping))
    DeskHeading("Quiet")
    DeskSettingRow(title: "Quiet hours", note: "What is due then waits until morning", isFirst: true) {
      HStack(spacing: 8) {
        DeskTimeChip(name: "Quiet from", time: to(\.quietStart))
        Text("to").look(DeskText.detail).foregroundStyle(DeskLook.dim)
        DeskTimeChip(name: "Quiet until", time: to(\.quietEnd))
      }
    }
    DeskSettingRow(title: "Weekends", note: appState.nudgePreferences.quieterWeekends ? "Only routines and the journal" : nil) {
      DeskPick(name: "Weekends", choices: [("Quieter", true), ("Same as weekdays", false)], selected: appState.nudgePreferences.quieterWeekends) { to(\.quieterWeekends).wrappedValue = $0 }
    }
    DeskSettingSwitch(title: "Join those that land together", note: "One notification for all within 10 minutes", isOn: to(\.mergeNearby))
  }

  private func to<Value>(_ path: WritableKeyPath<NudgePreferences, Value>) -> Binding<Value> {
    Binding(get: { appState.nudgePreferences[keyPath: path] }, set: { value in
      var all = appState.nudgePreferences
      all[keyPath: path] = value
      appState.setNudgePreferences(all)
    })
  }

  /// Those the Mac has to prepare, for which it should be running.
  private func prepared(_ path: WritableKeyPath<NudgePreferences, Bool>) -> Binding<Bool> {
    Binding(get: { to(path).wrappedValue }, set: { on in
      to(path).wrappedValue = on
#if os(macOS)
      if on, !login.isOn { offersLogin = true }
#endif
    })
  }
}

// MARK: - Connections

private struct DeskConnectionSettings: View {
  @EnvironmentObject private var appState: AppState
  @Environment(\.accessibilityReduceMotion) private var reduceMotion
  @State private var openService: Connection.Service?
  @State private var joining: Connection.Service?
  @State private var token = ""
  @State private var tokenName = ""

  var body: some View {
    let all = appState.connections
    ForEach(Array(all.enumerated()), id: \.element.id) { i, connection in
      DeskSettingRow(title: connection.name, note: connection.line, isProblem: connection.isProblem, isFirst: i == 0) { control(connection) }
      if openService == connection.service { DeskInset { options(connection) }.transition(.opacity) }
    }
    DeskSettingRow(title: "Everything at once", note: appState.integrationSyncInProgress ? "Checking…" : nil) {
      Button("Check now") { Task { await appState.syncIntegrationsNow() } }.buttonStyle(DeskEdgeStyle()).disabled(appState.integrationSyncInProgress)
    }
    if !appState.integrationDiagnosticsLines.isEmpty {
      DeskMore(title: "What the last check found") { DeskLines(lines: appState.integrationDiagnosticsLines) }
    }
    Color.clear.frame(height: 0).task { await appState.refreshIntegrationDiagnostics() }
  }

  @ViewBuilder
  private func control(_ connection: Connection) -> some View {
    let isOpen = openService == connection.service
    if connection.service == .iCloud {
      Button("Sync now") { appState.triggerICloudSync() }.buttonStyle(DeskEdgeStyle()).disabled(appState.iCloudSyncState == .syncing)
    } else if connection.isConnected || connection.service == .github {
      Button(isOpen ? "Close" : connection.isConnected ? "Options" : "Connect") { withAnimation(SerenityLook.Motion.calm(SerenityLook.Motion.ease(0.3), reduceMotion)) { openService = isOpen ? nil : connection.service } }
        .buttonStyle(DeskEdgeStyle()).accessibilityLabel("\(connection.isConnected ? "Options for" : "Connect") \(connection.name)")
    } else {
      Button(joining == connection.service ? "Connecting…" : "Connect") {
        joining = connection.service
        Task {
          if connection.service == .google { await appState.connectGoogleIntegration() } else { await appState.connectSlackIntegration() }
          joining = nil
        }
      }
      .buttonStyle(DeskEdgeStyle()).disabled(!connection.isPossible || joining != nil).accessibilityLabel("Connect \(connection.name)")
    }
  }

  @ViewBuilder
  private func options(_ connection: Connection) -> some View {
    switch connection.service {
    case .google:
      DeskSettingSwitch(title: "Keep checking", note: "Events in your main calendar come in as meetings, on their day", isFirst: true, isOn: Binding(get: { appState.googleIntegrationState.syncEnabled }, set: { on in Task { await appState.setGoogleIntegrationSyncEnabled(on) } }))
      leave("Google Calendar") { await appState.disconnectGoogleIntegration() }
    case .github: github
    case .slack:
      DeskSettingSwitch(title: "Keep checking", note: "Only while Serenity is open, in the channels you are in. Never your direct messages", isFirst: true, isOn: Binding(get: { appState.slackIntegrationState.syncEnabled }, set: { on in Task { await appState.setSlackIntegrationSyncEnabled(on) } }))
      DeskSettingRow(title: "Look for new messages") {
        let every = appState.slackPollIntervalMinutes
        DeskPick(name: "Look for new messages", choices: SettingsWords.polls + (SettingsWords.polls.contains { $0.value == every } ? [] : [("Every \(every) minutes", every)]), selected: every) { appState.setSlackPollIntervalMinutes($0) }
      }
      DeskSettingSwitch(title: "Include @here and @channel", isOn: relevance(\.includeBroadcastMentions))
      DeskSettingSwitch(title: "Include messages from bots", isOn: relevance(\.includeBotMessages))
      leave("Slack") { await appState.disconnectSlackIntegration() }
    case .iCloud: EmptyView()
    }
  }

  private func leave(_ name: String, _ run: @escaping () async -> Void) -> some View {
    DeskSettingRow(title: "Disconnect \(name)", note: "What came in stays") {
      Button("Disconnect") {
        Task {
          await run()
          openService = nil
        }
      }
      .buttonStyle(DeskEdgeStyle())
    }
  }

  @ViewBuilder
  private var github: some View {
    let tokens = appState.githubIntegrationState.tokens, key = token.trimmingCharacters(in: .whitespacesAndNewlines)
    if !tokens.isEmpty {
      DeskSettingSwitch(title: "Keep checking", isFirst: true, isOn: Binding(get: { appState.githubIntegrationState.syncEnabled }, set: { on in Task { await appState.setGitHubIntegrationSyncEnabled(on) } }))
    }
    ForEach(tokens) { one in
      DeskSettingRow(title: one.displayName, note: "\(one.username), \(one.maskedToken)") {
        DeskIconButton(icon: .bin, label: "Remove \(one.displayName)", size: 28, iconSize: 16) { Task { await appState.removeGitHubIntegrationToken(id: one.id) } }
        DeskSwitch(name: "Use \(one.displayName)", isOn: one.isActive) { _ in Task { await appState.toggleGitHubIntegrationToken(id: one.id) } }
      }
    }
    VStack(alignment: .leading, spacing: 8) {
      HStack(spacing: 8) {
        DeskSecretField(placeholder: tokens.isEmpty ? "Paste a token" : "Paste another token", text: $token)
        DeskRingField(id: .own("github-name"), placeholder: "A name for it", text: $tokenName).frame(width: 150)
        Button("Add") {
          let name = tokenName.trimmingCharacters(in: .whitespacesAndNewlines)
          Task {
            await appState.addGitHubIntegrationToken(token: key, displayName: name.isEmpty ? nil : name)
            if appState.githubIntegrationState.lastError == nil { (token, tokenName) = ("", "") }
          }
        }
        .buttonStyle(DeskQuietStyle(look: .strong)).disabled(key.isEmpty)
      }
      DeskSettingNote("Made at github.com/settings/tokens, with the repo scope.")
    }
    .padding(.vertical, 12)
  }

  private func relevance(_ path: WritableKeyPath<SlackRelevanceSettings, Bool>) -> Binding<Bool> {
    Binding(get: { appState.slackRelevanceSettings[keyPath: path] }, set: { on in
      var all = appState.slackRelevanceSettings
      all[keyPath: path] = on
      appState.setSlackRelevanceSettings(all)
    })
  }
}

/// Plain lines to read or copy when something is wrong.
struct DeskLines: View {
  let lines: [String]
  var body: some View {
    VStack(alignment: .leading, spacing: 5) {
      ForEach(Array(lines.enumerated()), id: \.offset) { Text(verbatim: $0.element).look(DeskText.detail).foregroundStyle(DeskLook.dim).fixedSize(horizontal: false, vertical: true) }
    }
    .textSelection(.enabled)
    .padding(.bottom, 10)
  }
}

// MARK: - App lock

private struct DeskLockSettings: View {
  @EnvironmentObject private var appState: AppState
  @State private var password = ""
  @State private var again = ""
  @State private var problem: String?

  /// Turned on, but without a password yet.
  private var needsPassword: Bool { appState.settings.localLockEnabled && appState.localLockStatus == .disabled }

  var body: some View {
    DeskSettingSwitch(title: "Lock Serenity", note: needsPassword ? "Choose a password to finish" : "Asks before it shows anything", isFirst: true, isOn: Binding(get: { appState.settings.localLockEnabled }, set: { on in
      if on { appState.settings.localLockEnabled = true } else {
        Task {
          await appState.handleLocalLockToggle(false)
          (password, again, problem) = ("", "", nil)
        }
      }
    }))
    if needsPassword { choosing } else if appState.settings.localLockEnabled {
      DeskSettingRow(title: "Open with Touch ID or Face ID", note: biometrics.note, isProblem: !biometrics.works) { Text(biometrics.works ? "On" : "Not possible").look(DeskText.detail).foregroundStyle(DeskLook.dim) }
      DeskSettingRow(title: "Lock now") { Button("Lock") { Task { await appState.lockAppNow() } }.buttonStyle(DeskEdgeStyle()) }
    }
  }

  private var biometrics: (works: Bool, note: String) {
    switch appState.biometricAvailability {
    case .available: (true, "Your password works too")
    case .unavailable(let reason): (false, reason)
    }
  }

  private var choosing: some View {
    VStack(alignment: .leading, spacing: 8) {
      DeskSecretField(placeholder: "A password", text: $password)
      DeskSecretField(placeholder: "The same again", text: $again)
      if let problem { DeskSettingNote(problem, isProblem: true) }
      Button("Turn the lock on") {
        let one = password.trimmingCharacters(in: .whitespacesAndNewlines), two = again.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !one.isEmpty else { return problem = "It cannot be empty" }
        guard one == two else { return problem = "The two are not the same" }
        problem = nil
        Task {
          await appState.handleLocalLockToggle(true, password: one)
          if case .unlocked = appState.localLockStatus { (password, again) = ("", "") }
        }
      }
      .buttonStyle(DeskQuietStyle(look: .strong))
      .padding(.top, 4)
    }
    .frame(maxWidth: 320)
    .padding(.vertical, 10)
  }
}
