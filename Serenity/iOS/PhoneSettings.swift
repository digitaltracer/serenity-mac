#if os(iOS)
import SwiftUI

/// The parts of Settings, each on a page of its own.
enum PhoneSettingsPart: String, CaseIterable {
  case appearance, reminders, ai, connections, lock

  var title: String {
    switch self {
    case .appearance: "Appearance"
    case .reminders: "Reminders"
    case .ai: "AI"
    case .connections: "Connections"
    case .lock: "App lock"
    }
  }

  init?(_ tab: SettingsTab) {
    switch tab {
    case .appearance: self = .appearance
    case .nudges: self = .reminders
    case .aiProvider: self = .ai
    case .appLock: self = .lock
    default: return nil
    }
  }
}

struct PhoneSettingsPage: View {
  @EnvironmentObject private var appState: AppState
  @EnvironmentObject private var pages: PhonePages

  var body: some View {
    PhonePageBody(title: "Settings") {
      ForEach(PhoneSettingsPart.allCases, id: \.self) { part in
        PhoneLinkRow(title: part.title, note: note(part), isLast: part == .lock) { pages.open(.setting(part)) }
      }
      Text("Claude, costs and where your data is kept are on the Mac.").look(PhoneText.note).foregroundStyle(PhoneLook.dim).padding(.top, 20)
    }
    .onAppear(perform: goOn)
    .onChange(of: appState.pendingSettingsTab) { goOn() }
  }

  /// A link or a hint asked for one part.
  private func goOn() {
    guard let tab = appState.pendingSettingsTab else { return }
    appState.pendingSettingsTab = nil
    if let part = PhoneSettingsPart(tab) { pages.open(.setting(part)) }
  }

  private func note(_ part: PhoneSettingsPart) -> String {
    switch part {
    case .appearance: return appState.themePreference.title
    case .reminders:
      if !appState.showNudgesOnThisDevice && !appState.notificationsEnabled { return "Off on this iPhone" }
      let lead = SettingsWords.leads.first { $0.value == appState.notificationLeadMinutes }?.title.lowercased()
      return appState.notificationsEnabled ? "On, \(lead ?? "\(appState.notificationLeadMinutes) minutes before")" : "Only the daily ones"
    case .ai:
      let on = appState.aiCredentials.filter(\.enabled).map(\.name)
      return on.isEmpty ? "Off" : StandupWords.list(on)
    case .connections:
      let all = appState.connections, joined = all.filter(\.isConnected).count
      return all.contains { $0.isProblem && $0.service != .iCloud } ? "One needs a look" : joined == 0 ? "None yet" : joined == 1 ? "1 connection" : "\(joined) connections"
    case .lock: return appState.settings.localLockEnabled ? "On" : "Off"
    }
  }
}

struct PhoneSettingPage: View {
  let part: PhoneSettingsPart

  var body: some View {
    PhonePageBody(title: part.title) {
      switch part {
      case .appearance: PhoneAppearanceSettings()
      case .reminders: PhoneReminderSettings()
      case .ai: PhoneAISettings()
      case .connections: PhoneConnectionSettings()
      case .lock: PhoneLockSettings()
      }
    }
  }
}

// MARK: - Rows

/// What can be set, a line about it, and the control.
struct PhoneSettingRow<Control: View>: View {
  let title: String
  var note: String?
  var noteIsProblem = false
  /// The control goes under the words.
  var isWide = false
  var isFirst = false
  @ViewBuilder let control: Control
  @Environment(\.dynamicTypeSize) private var typeSize

  var body: some View {
    let line = isWide || typeSize.isAccessibilitySize ? AnyLayout(VStackLayout(alignment: .leading, spacing: 8)) : AnyLayout(HStackLayout(spacing: 12))
    line {
      VStack(alignment: .leading, spacing: 1) {
        Text(title).look(PhoneText.body).foregroundStyle(PhoneLook.ink)
        if let note { Text(note).look(PhoneText.detail).foregroundStyle(noteIsProblem ? PhoneLook.late : PhoneLook.dim) }
      }
      .fixedSize(horizontal: false, vertical: true)
      .frame(maxWidth: .infinity, alignment: .leading)
      control
    }
    .padding(.vertical, 10)
    .frame(minHeight: 66)
    .overlay(alignment: .top) { if !isFirst { PhoneLook.hairline.frame(height: 1) } }
  }
}

private struct PhoneSettingSwitch: View {
  let title: String
  var note: String?
  var isFirst = false
  let isOn: Binding<Bool>
  /// Shown while it is on.
  var time: Binding<ClockTime>?

  var body: some View {
    PhoneSettingRow(title: title, note: note, isFirst: isFirst) {
      HStack(spacing: 10) {
        if let time, isOn.wrappedValue { ClockTimePicker(label: "\(title), time", time: time).tint(PhoneLook.sun) }
        PhoneSwitch(name: title, isOn: isOn.wrappedValue) { isOn.wrappedValue = $0 }
      }
    }
  }
}

// MARK: - Appearance

private struct PhoneAppearanceSettings: View {
  @EnvironmentObject private var appState: AppState

  var body: some View {
    VStack(alignment: .leading, spacing: 0) {
      PhonePageHeading("Theme").padding(.top, -14)
      LazyVGrid(columns: [GridItem(.flexible(), spacing: 12), GridItem(.flexible())], spacing: 14) {
        ForEach(AppThemePreference.allCases) { theme in
          let isOn = appState.themePreference == theme
          Button {
            PhoneHaptics.selection()
            appState.setThemePreference(theme)
          } label: {
            VStack(spacing: 8) {
              PhoneThemePicture(theme: theme)
                .overlay { if isOn { RoundedRectangle(cornerRadius: 14, style: .circular).stroke(PhoneLook.ink, lineWidth: 1.5).padding(-3.5) } }
              Text(theme.title).look(PhoneText.note).foregroundStyle(isOn ? PhoneLook.ink : PhoneLook.dim)
            }
            .contentShape(Rectangle())
          }
          .buttonStyle(.plain)
          .accessibilityElement(children: .combine)
          .accessibilityAddTraits(isOn ? [.isButton, .isSelected] : .isButton)
        }
      }
      .padding(.horizontal, 4)
      PhonePageHeading("Your day")
      PhoneSettingRow(title: "Starts at", note: "Plan puts nothing before this", isFirst: true) { hour(.start) }
      PhoneSettingRow(title: "Ends at", note: "And nothing after this") { hour(.end) }
      ForEach(Array(appState.dayHours.summary().enumerated()), id: \.offset) { _, line in
        VStack(alignment: .leading, spacing: 1) {
          Text(line.when).look(PhoneText.detail).foregroundStyle(PhoneLook.ink.opacity(0.74))
          Text(line.what).look(PhoneText.detail).foregroundStyle(PhoneLook.dim).fixedSize(horizontal: false, vertical: true)
        }
        .padding(.top, 8)
        .accessibilityElement(children: .combine)
      }
      PhonePageHeading("With thanks to")
      ForEach([
        (ExerciseLibrary.dataCredit, ExerciseLibrary.dataLicenceURL),
        (ExerciseLibrary.credit, ExerciseLibrary.licenceURL),
        (ExerciseLibrary.muscleMapCredit, ExerciseLibrary.muscleMapLicenceURL),
      ], id: \.0) { line, url in
        Link(destination: url) {
          Text("\(line) \(Text("Licence").underline())").look(PhoneText.detail).foregroundStyle(PhoneLook.dim).multilineTextAlignment(.leading).frame(maxWidth: .infinity, minHeight: 36, alignment: .leading)
        }
      }
    }
  }

  private func hour(_ edge: DayHours.Edge) -> some View {
    ClockTimePicker(label: edge == .start ? "The day starts at" : "The day ends at", time: Binding(
      get: { edge == .start ? appState.dayHours.start : appState.dayHours.end },
      set: { picked in
        appState.setDayHours(DayHours.corrected(start: edge == .start ? picked : appState.dayHours.start, end: edge == .end ? picked : appState.dayHours.end, editing: edge))
      }
    ))
    .tint(PhoneLook.sun)
  }
}

/// The theme as a small page of its own.
private struct PhoneThemePicture: View {
  let theme: AppThemePreference

  private static let light = (ground: Color(red: 0.957, green: 0.953, blue: 0.941), line: Color(red: 0.76, green: 0.75, blue: 0.73))
  private static let black = (ground: Color.black, line: Color(red: 0.23, green: 0.23, blue: 0.22))
  private static let midnight = (ground: Color(red: 0.055, green: 0.067, blue: 0.09), line: Color(red: 0.26, green: 0.29, blue: 0.38))

  var body: some View {
    let shape = RoundedRectangle(cornerRadius: 11, style: .circular)
    ZStack {
      switch theme {
      case .light: page(Self.light)
      case .trueBlack: page(Self.black)
      case .dark: page(Self.midnight)
      case .system:
        page(Self.light)
        page(Self.midnight).mask {
          GeometryReader { box in
            Path { $0.addLines([CGPoint(x: box.size.width * 0.58, y: 0), CGPoint(x: box.size.width, y: 0), CGPoint(x: box.size.width, y: box.size.height), CGPoint(x: box.size.width * 0.42, y: box.size.height)]) }
          }
        }
      }
    }
    .frame(height: 92)
    .clipShape(shape)
    .overlay(shape.strokeBorder(Color.gray.opacity(0.4), lineWidth: 1))
    .accessibilityHidden(true)
  }

  /// The hill, the sun and three lines.
  private func page(_ colours: (ground: Color, line: Color)) -> some View {
    GeometryReader { box in
      let w = box.size.width, h = box.size.height
      colours.ground
      Circle().fill(Color(red: 0.91, green: 0.44, blue: 0.25)).frame(width: 10, height: 10).position(x: w * 0.68, y: h * 0.2)
      Path { path in
        path.move(to: CGPoint(x: 0, y: h * 0.46))
        path.addCurve(to: CGPoint(x: w, y: h * 0.38), control1: CGPoint(x: w * 0.35, y: h * 0.12), control2: CGPoint(x: w * 0.6, y: h * 0.62))
        path.addLine(to: CGPoint(x: w, y: h * 0.52))
        path.addLine(to: CGPoint(x: 0, y: h * 0.52))
      }
      .fill(colours.line)
      ForEach(0..<3, id: \.self) { n in Capsule().fill(colours.line).frame(width: w * [0.5, 0.72, 0.42][n], height: 4).offset(x: w * 0.12, y: h * (0.64 + 0.12 * Double(n))) }
    }
  }
}

// MARK: - Reminders

private struct PhoneReminderSettings: View {
  @EnvironmentObject private var appState: AppState
  @Environment(\.accessibilityReduceMotion) private var reduceMotion

  var body: some View {
    VStack(alignment: .leading, spacing: 0) {
      if appState.notificationsDenied, appState.showNudgesOnThisDevice || appState.notificationsEnabled {
        VStack(alignment: .leading, spacing: 4) {
          Text("The iPhone does not let Serenity send notifications, so none of these arrive.").look(PhoneText.note).foregroundStyle(PhoneLook.late).fixedSize(horizontal: false, vertical: true)
          Button("Open the iPhone's settings") { if let url = URL(string: UIApplication.openSettingsURLString) { UIApplication.shared.open(url) } }.buttonStyle(PhoneQuietStyle(isStrong: true)).padding(.leading, -12)
        }
        .padding(.bottom, 6)
      }
      PhonePageHeading("When a task is due").padding(.top, -14)
      PhoneSettingSwitch(title: "Remind me", note: "Tasks without a time remind you at 9 in the morning", isFirst: true, isOn: Binding(get: { appState.notificationsEnabled }, set: { on in Task { await appState.setNotificationsEnabled(on) } }))
      if appState.notificationsEnabled {
        PhoneSettingRow(title: "How early") {
          PhonePick(name: "How early", choices: SettingsWords.leads, selected: appState.notificationLeadMinutes) { appState.setNotificationLeadMinutes($0) }
        }
      }
      PhonePageHeading("Nudges")
      PhoneSettingSwitch(title: "On this iPhone", note: "Turn this off on one device, so that a nudge does not arrive on both. The choices below are the same everywhere", isFirst: true, isOn: Binding(get: { appState.showNudgesOnThisDevice }, set: { appState.setShowNudgesOnThisDevice($0) }))
      if appState.showNudgesOnThisDevice { nudges.transition(.opacity) }
    }
    .animation(SerenityLook.Motion.calm(SerenityLook.Motion.row, reduceMotion), value: appState.showNudgesOnThisDevice)
    .animation(SerenityLook.Motion.calm(SerenityLook.Motion.row, reduceMotion), value: appState.notificationsEnabled)
    .task { await appState.requestNudgePermissionIfNeeded() }
  }

  @ViewBuilder
  private var nudges: some View {
    PhonePageHeading("Your day")
    PhoneSettingSwitch(title: "Morning brief", note: "Meetings, what is due, and a free window for focus", isFirst: true, isOn: to(\.morningBrief.enabled), time: to(\.morningBrief.time))
    PhoneSettingSwitch(title: "Routines at risk", note: "Only when a routine would miss its week", isOn: to(\.routinesAtRisk))
    PhoneSettingSwitch(title: "Close the day", note: "What is left, with one tap to move it to tomorrow", isOn: to(\.eveningShutdown.enabled), time: to(\.eveningShutdown.time))
    PhoneSettingSwitch(title: "Journal", note: "If you have not written. Opens an empty page. It never writes for you", isOn: to(\.journal.enabled), time: to(\.journal.time))
    PhonePageHeading("Work")
    PhoneSettingSwitch(title: "Plan my day", note: "Focus that fits between meetings, for you to book", isFirst: true, isOn: to(\.planDay.enabled), time: to(\.planDay.time))
    PhoneSettingSwitch(title: "Follow up after meetings", note: "Asks what came out of one with other people", isOn: to(\.meetingFollowUps))
    PhoneSettingSwitch(title: "Stand-up is ready", note: "15 minutes before your first meeting", isOn: to(\.standupReady))
    PhoneSettingSwitch(title: "Suggested tasks", note: "From Slack and GitHub, for you to add or dismiss", isOn: to(\.suggestedTasks))
    PhoneSettingSwitch(title: "Things that keep slipping", note: "A task moved three times, or a goal falling behind", isOn: to(\.slipping))
    PhonePageHeading("Quiet")
    PhoneSettingRow(title: "Quiet hours", note: "What is due then waits until morning", isWide: true, isFirst: true) {
      HStack(spacing: 8) {
        ClockTimePicker(label: "Quiet from", time: to(\.quietStart))
        Text("to").look(PhoneText.note).foregroundStyle(PhoneLook.dim)
        ClockTimePicker(label: "Quiet until", time: to(\.quietEnd))
      }
      .tint(PhoneLook.sun)
    }
    PhoneSettingRow(title: "Weekends", note: appState.nudgePreferences.quieterWeekends ? "Only routines and the journal" : nil) {
      PhonePick(name: "Weekends", choices: [("Quieter", true), ("Same as weekdays", false)], selected: appState.nudgePreferences.quieterWeekends) { to(\.quieterWeekends).wrappedValue = $0 }
    }
    PhoneSettingSwitch(title: "Join those that land together", note: "One notification for all within 10 minutes", isOn: to(\.mergeNearby))
  }

  private func to<Value>(_ path: WritableKeyPath<NudgePreferences, Value>) -> Binding<Value> {
    Binding(get: { appState.nudgePreferences[keyPath: path] }, set: { value in
      var all = appState.nudgePreferences
      all[keyPath: path] = value
      appState.setNudgePreferences(all)
    })
  }
}

// MARK: - AI

private struct PhoneAISettings: View {
  @EnvironmentObject private var appState: AppState
  @Environment(\.accessibilityReduceMotion) private var reduceMotion
  @AppStorage(VoiceTranscriptionSettings.modelKey) private var voiceModel = VoiceTranscriptionModel.gpt4oTranscribe.rawValue
  @AppStorage(VoiceTranscriptionSettings.vocabularyKey) private var vocabulary = ""
  @AppStorage(VoiceTranscriptionSettings.sourceKey) private var voiceSource = ""
  @State private var form: KeyForm?
  @State private var removing: AICredentialEntity?
  @State private var isTesting = false

  var body: some View {
    VStack(alignment: .leading, spacing: 0) {
      PhonePageHeading("Providers").padding(.top, -14)
      if appState.aiCredentials.isEmpty {
        Text("Without one, everything still works. Speech, photos and long notes are sorted better with one.").look(PhoneText.note).foregroundStyle(PhoneLook.dim).fixedSize(horizontal: false, vertical: true).padding(.vertical, 8)
      }
      ForEach(Array(appState.aiCredentials.enumerated()), id: \.element.id) { i, key in row(key, isFirst: i == 0) }
      if form == nil {
        Button("Add a provider") { withAnimation(SerenityLook.Motion.calm(SerenityLook.Motion.row, reduceMotion)) { form = KeyForm() } }.buttonStyle(PhoneQuietStyle(isStrong: true)).padding(.leading, -12)
      } else {
        PhoneKeyForm(form: Binding(get: { form ?? KeyForm() }, set: { form = $0 })) { withAnimation(SerenityLook.Motion.calm(SerenityLook.Motion.row, reduceMotion)) { form = nil } }.padding(.top, 8)
      }
      voice
      PhonePageHeading("Weekly review")
      PhoneSettingSwitch(title: "Let the review read my journal", note: "On this device only. When on, moods, tags and words from it can be quoted in the review, and go to your AI provider with the rest of the week", isFirst: true, isOn: $appState.reviewUsesJournal)
    }
    .confirmationDialog("Remove \(removing?.name ?? "this key")?", isPresented: Binding(get: { removing != nil }, set: { if !$0 { removing = nil } }), titleVisibility: .visible, presenting: removing) { key in
      Button("Remove", role: .destructive) { Task { await appState.deleteAICredential(id: key.id) } }
    } message: { _ in Text("The key is deleted from the keychain. You would have to paste it again.") }
  }

  private func row(_ key: AICredentialEntity, isFirst: Bool) -> some View {
    let place = SettingsWords.place(key), isBusy = appState.aiModelRefreshesInFlight.contains(key.id)
    let used = key.totalRequests == 0 ? "not used yet" : "\(key.totalRequests.formatted()) requests"
    return VStack(alignment: .leading, spacing: 0) {
      PhoneSettingRow(title: key.name, note: (place == key.name ? [used] : [place, used]).joined(separator: ", ").capitalizedFirst, isFirst: isFirst) {
        PhoneSwitch(name: "Use \(key.name)", isOn: key.enabled) { on in Task { await appState.updateAICredentialEnabled(id: key.id, enabled: on) } }
      }
      HStack(spacing: 0) {
        PhonePick(name: "Model of \(key.name)", choices: SettingsWords.models(key, catalogue: appState.aiModelCatalog), selected: key.modelPreference ?? "") { model in Task { await appState.updateAICredentialModel(id: key.id, modelPreference: model) } }
        Spacer(minLength: 4)
        if isBusy { ProgressView().frame(width: 40, height: 44) } else {
          PhoneIconButton(icon: .repeats, label: "Look for new models of \(key.name)") { Task { await appState.refreshAICredentialModels(id: key.id) } }
        }
        PhoneIconButton(icon: .bin, label: "Remove \(key.name)") { removing = key }.padding(.trailing, -8)
      }
      .padding(.top, -6)
      .padding(.bottom, 8)
    }
  }

  // MARK: Voice

  @ViewBuilder
  private var voice: some View {
    let source = VoiceTranscriptionSource.resolve(stored: voiceSource, credentials: appState.aiCredentials), keys = VoiceTranscriptionSource.transcribingKeys(in: appState.aiCredentials)
    let model = VoiceTranscriptionModel(rawValue: voiceModel) ?? .gpt4oTranscribe
    let key: AICredentialEntity? = { if case .key(let id) = source { keys.first { $0.id == id } } else { nil } }()
    PhonePageHeading("Voice")
    PhoneSettingRow(title: "Turn speech into words with", note: key == nil ? "On this iPhone" : "Apple dictation steps in if it cannot be reached", isWide: true, isFirst: true) {
      PhonePick(name: "Turn speech into words with", choices: [("Apple dictation", VoiceTranscriptionSource.appleDictation.storedValue)] + keys.map { ($0.name, VoiceTranscriptionSource.key(id: $0.id).storedValue) }, selected: key.map { VoiceTranscriptionSource.key(id: $0.id).storedValue } ?? VoiceTranscriptionSource.appleDictation.storedValue) { voiceSource = $0 }
    }
    if let key {
      let status = isTesting ? VoiceKeyTestStatus.testing : VoiceTranscriptionSettings.testStatus(credentialID: key.id, model: model)
      PhoneSettingRow(title: "Quality", note: String(format: "$%.3f a minute", model.usdPerMinute)) {
        PhonePick(name: "Quality", choices: VoiceTranscriptionModel.allCases.map { (SettingsWords.title($0), $0) }, selected: model) { voiceModel = $0.rawValue }
      }
      PhoneSettingRow(title: "Does it work?", note: said(status), noteIsProblem: { if case .failed = status { true } else { false } }()) {
        Button("Test") { test(key, model) }.buttonStyle(PhoneChoiceStyle(isOn: false)).disabled(isTesting)
      }
    } else if !appState.aiCredentials.contains(where: { $0.provider == .openai }), form == nil {
      Button("Add an OpenAI key for better words") {
        var new = KeyForm()
        new.provider = .openai
        withAnimation(SerenityLook.Motion.calm(SerenityLook.Motion.row, reduceMotion)) { form = new }
      }
      .buttonStyle(PhoneQuietStyle())
      .padding(.leading, -12)
    }
    PhoneSettingRow(title: "Words it should know", note: "Names and terms, with commas between them", isWide: true) {
      PhoneRingField(prompt: "Meera, Northwind, Alfama", text: $vocabulary).autocorrectionDisabled()
    }
    Text(SettingsWords.voicePrivacy(key: key, sorter: AppState.preferredCredential(in: appState.aiCredentials, activeProvider: appState.aiSettings.activeProvider), device: "this iPhone"))
      .look(PhoneText.detail).foregroundStyle(PhoneLook.dim).fixedSize(horizontal: false, vertical: true).padding(.top, 6)
  }

  private func said(_ status: VoiceKeyTestStatus) -> String {
    switch status {
    case .notTested: "Not tried yet"
    case .testing: "Trying…"
    case .ready: "It worked the last time"
    case .failed(let why): why
    }
  }

  private func test(_ key: AICredentialEntity, _ model: VoiceTranscriptionModel) {
    isTesting = true
    Task {
      var failure: String?
      do { try await appState.testVoiceTranscription(credentialID: key.id, model: model) } catch { failure = (error as? LocalizedError)?.errorDescription ?? error.localizedDescription }
      VoiceTranscriptionSettings.recordTest(credentialID: key.id, model: model, failure: failure)
      isTesting = false
    }
  }
}

private struct PhoneKeyForm: View {
  @EnvironmentObject private var appState: AppState
  @Binding var form: KeyForm
  let close: () -> Void
  @State private var isAdding = false

  private var cannotAdd: Bool { isAdding || form.isTaken(besides: appState.aiCredentials) }

  var body: some View {
    VStack(alignment: .leading, spacing: 10) {
      PhoneChoices(choices: SettingsWords.providers.map { (SettingsWords.name($0), $0) }, selected: form.provider, edge: 18) { form.provider = $0 }
      if form.provider == .custom {
        PhoneRingField(prompt: "https://example.com/llm/", text: $form.domain).keyboardType(.URL).textInputAutocapitalization(.never).autocorrectionDisabled()
        Text("Any service that speaks the OpenAI API.").look(PhoneText.detail).foregroundStyle(PhoneLook.dim)
      }
      PhoneSecretField(prompt: "Paste the key", text: $form.key)
      switch form.check {
      case .good(let models):
        Text("The key works, with \(models.count) model\(models.count == 1 ? "" : "s")").look(PhoneText.note).foregroundStyle(PhoneLook.ink)
        if !models.isEmpty { PhonePick(name: "Model", choices: [("Default model", "")] + models.map { ($0, $0) }, selected: form.model) { form.model = $0 } }
      case .bad(let why): Text(why).look(PhoneText.note).foregroundStyle(PhoneLook.late).fixedSize(horizontal: false, vertical: true)
      case .checking: Text("Checking…").look(PhoneText.note).foregroundStyle(PhoneLook.dim)
      case .none: Text("It is kept in the keychain.").look(PhoneText.detail).foregroundStyle(PhoneLook.dim)
      }
      PhoneRingField(prompt: "A name for it, if you like", text: $form.name)
      if form.isTaken(besides: appState.aiCredentials), !isAdding { Text("There is already one with that name").look(PhoneText.note).foregroundStyle(PhoneLook.late) }
      HStack(spacing: 2) {
        if case .good = form.check { add("Add") } else {
          Button("Check it") {
            form.check = .checking
            Task {
              let asked = form, result = await appState.check(asked)
              if form.key == asked.key, form.provider == asked.provider { form.check = result }
            }
          }
          .buttonStyle(PhoneLightStyle())
          .disabled(!form.isComplete || form.check == .checking)
          if case .bad = form.check { add("Add anyway", quiet: true) }
        }
        Button("Cancel") {
          form.key = ""
          close()
        }
        .buttonStyle(PhoneQuietStyle())
      }
    }
    .padding(EdgeInsets(top: 16, leading: 18, bottom: 12, trailing: 18))
    .modifier(PhoneOpenCard(isOpen: true))
    .padding(.horizontal, -8)
  }

  @ViewBuilder
  private func add(_ title: String, quiet: Bool = false) -> some View {
    let run = {
      isAdding = true
      let adding = form
      // Emptied first: iOS offers to save what is left in a secret field that goes away.
      form.key = ""
      Task {
        if await appState.add(adding) { close() } else { form = adding }
        isAdding = false
      }
    }
    if quiet { Button(title) { _ = run() }.buttonStyle(PhoneQuietStyle(isStrong: true)).disabled(cannotAdd) } else { Button(title) { _ = run() }.buttonStyle(PhoneLightStyle()).disabled(cannotAdd) }
  }
}

private struct PhoneSecretField: View {
  let prompt: String
  @Binding var text: String
  /// Keeps iOS from offering to save a key as the password of a website.
  var content: UITextContentType? = .oneTimeCode

  var body: some View {
    SecureField("", text: $text, prompt: Text(prompt).foregroundStyle(PhoneLook.dim))
      .textContentType(content)
      .look(SerenityLook.TextStyle(size: 16, scalesWith: .callout))
      .foregroundStyle(PhoneLook.ink)
      .tint(PhoneLook.sun)
      .padding(.horizontal, 15)
      .frame(minHeight: 42)
      .overlay(Capsule().strokeBorder(PhoneLook.ink.opacity(0.16), lineWidth: 1))
      .accessibilityLabel(prompt)
  }
}

// MARK: - Connections

private struct PhoneConnectionSettings: View {
  @EnvironmentObject private var appState: AppState
  @ObservedObject private var health = PhoneHealthLink.shared
  @Environment(\.accessibilityReduceMotion) private var reduceMotion
  @State private var openService: Connection.Service?
  @State private var isConnecting: Connection.Service?
  @State private var token = ""
  @State private var tokenName = ""
  @State private var showsLast = false

  var body: some View {
    VStack(alignment: .leading, spacing: 0) {
      let all = appState.connections
      ForEach(Array(all.enumerated()), id: \.element.id) { i, connection in
        PhoneSettingRow(title: connection.name, note: connection.line, noteIsProblem: connection.isProblem, isFirst: i == 0) { control(connection) }
        if openService == connection.service { options(connection).transition(.opacity.combined(with: .offset(y: -6))) }
      }
      if health.isAvailable {
        PhoneSettingRow(title: "Apple Health", note: health.connected ? "Workouts from your Watch, with heart rate. What it may read is set in the Health app" : "Workouts from your Watch, with heart rate") {
          if health.connected { Text("On").look(PhoneText.note).foregroundStyle(PhoneLook.dim) } else { Button("Connect") { Task { await health.connect(appState: appState) } }.buttonStyle(PhoneChoiceStyle(isOn: false)) }
        }
      }
      PhoneSettingRow(title: "Everything at once", note: appState.integrationSyncInProgress ? "Checking…" : nil) {
        Button("Check now") { Task { await appState.syncIntegrationsNow() } }.buttonStyle(PhoneChoiceStyle(isOn: false)).disabled(appState.integrationSyncInProgress)
      }
      last
    }
    .task { await appState.refreshIntegrationDiagnostics() }
  }

  @ViewBuilder
  private func control(_ connection: Connection) -> some View {
    if connection.service == .iCloud {
      Button("Sync now") { appState.triggerICloudSync() }.buttonStyle(PhoneChoiceStyle(isOn: false)).disabled(appState.iCloudSyncState == .syncing)
    } else if connection.isConnected || connection.service == .github {
      Button(connection.isConnected ? "Options" : "Connect") { withAnimation(SerenityLook.Motion.calm(SerenityLook.Motion.row, reduceMotion)) { openService = openService == connection.service ? nil : connection.service } }
        .buttonStyle(PhoneChoiceStyle(isOn: openService == connection.service))
        .accessibilityLabel("\(connection.isConnected ? "Options for" : "Connect") \(connection.name)")
    } else {
      Button(isConnecting == connection.service ? "Connecting…" : "Connect") {
        isConnecting = connection.service
        Task {
          if connection.service == .google { await appState.connectGoogleIntegration() } else { await appState.connectSlackIntegration() }
          isConnecting = nil
        }
      }
      .buttonStyle(PhoneChoiceStyle(isOn: false))
      .disabled(!connection.isPossible || isConnecting != nil)
      .opacity(connection.isPossible ? 1 : 0.4)
      .accessibilityLabel("Connect \(connection.name)")
    }
  }

  private func options(_ connection: Connection) -> some View {
    VStack(alignment: .leading, spacing: 0) {
      switch connection.service {
      case .google:
        PhoneSettingSwitch(title: "Keep checking", note: "Events in your main calendar come in as meetings, on their day", isFirst: true, isOn: Binding(get: { appState.googleIntegrationState.syncEnabled }, set: { on in Task { await appState.setGoogleIntegrationSyncEnabled(on) } }))
        leave("Disconnect Google Calendar") { await appState.disconnectGoogleIntegration() }
      case .github: github
      case .slack: slack
      case .iCloud: EmptyView()
      }
    }
    .padding(.horizontal, 16)
    .padding(.vertical, 2)
    .background(PhoneLook.card, in: RoundedRectangle(cornerRadius: 20, style: .circular))
    .padding(.bottom, 12)
  }

  private func leave(_ title: String, _ run: @escaping () async -> Void) -> some View {
    Button(title) {
      Task {
        await run()
        openService = nil
      }
    }
    .buttonStyle(PhoneQuietStyle())
    .foregroundStyle(PhoneLook.late)
    .padding(.leading, -12)
  }

  @ViewBuilder
  private var github: some View {
    let tokens = appState.githubIntegrationState.tokens
    if !tokens.isEmpty {
      PhoneSettingSwitch(title: "Keep checking", isFirst: true, isOn: Binding(get: { appState.githubIntegrationState.syncEnabled }, set: { on in Task { await appState.setGitHubIntegrationSyncEnabled(on) } }))
    }
    ForEach(tokens) { one in
      PhoneSettingRow(title: one.displayName, note: "\(one.username), \(one.maskedToken)") {
        HStack(spacing: 2) {
          PhoneIconButton(icon: .bin, label: "Remove \(one.displayName)") { Task { await appState.removeGitHubIntegrationToken(id: one.id) } }
          PhoneSwitch(name: "Use \(one.displayName)", isOn: one.isActive) { _ in Task { await appState.toggleGitHubIntegrationToken(id: one.id) } }
        }
      }
    }
    VStack(alignment: .leading, spacing: 8) {
      PhoneSecretField(prompt: tokens.isEmpty ? "Paste a token" : "Paste another token", text: $token)
      HStack(spacing: 8) {
        PhoneRingField(prompt: "A name for it", text: $tokenName)
        Button("Add") {
          let (key, name) = (token.trimmingCharacters(in: .whitespacesAndNewlines), tokenName.trimmingCharacters(in: .whitespacesAndNewlines))
          Task {
            await appState.addGitHubIntegrationToken(token: key, displayName: name.isEmpty ? nil : name)
            if appState.githubIntegrationState.lastError == nil { (token, tokenName) = ("", "") }
          }
        }
        .buttonStyle(PhoneLightStyle())
        .disabled(token.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
      }
      Text("Made at github.com/settings/tokens, with the repo scope.").look(PhoneText.detail).foregroundStyle(PhoneLook.dim)
    }
    .padding(.vertical, 12)
  }

  @ViewBuilder
  private var slack: some View {
    PhoneSettingSwitch(title: "Keep checking", note: "Only while Serenity is open, in the channels you are in. Never your direct messages", isFirst: true, isOn: Binding(get: { appState.slackIntegrationState.syncEnabled }, set: { on in Task { await appState.setSlackIntegrationSyncEnabled(on) } }))
    PhoneSettingRow(title: "Look for new messages") {
      PhonePick(name: "Look for new messages", choices: SettingsWords.polls.contains { $0.value == appState.slackPollIntervalMinutes } ? SettingsWords.polls : SettingsWords.polls + [("Every \(appState.slackPollIntervalMinutes) minutes", appState.slackPollIntervalMinutes)], selected: appState.slackPollIntervalMinutes) { appState.setSlackPollIntervalMinutes($0) }
    }
    PhoneSettingSwitch(title: "Include @here and @channel", isOn: relevance(\.includeBroadcastMentions))
    PhoneSettingSwitch(title: "Include messages from bots", isOn: relevance(\.includeBotMessages))
    leave("Disconnect Slack") { await appState.disconnectSlackIntegration() }
  }

  private func relevance(_ path: WritableKeyPath<SlackRelevanceSettings, Bool>) -> Binding<Bool> {
    Binding(get: { appState.slackRelevanceSettings[keyPath: path] }, set: { on in
      var all = appState.slackRelevanceSettings
      all[keyPath: path] = on
      appState.setSlackRelevanceSettings(all)
    })
  }

  @ViewBuilder
  private var last: some View {
    let lines = appState.integrationDiagnosticsLines
    if !lines.isEmpty {
      Button { withAnimation(SerenityLook.Motion.calm(SerenityLook.Motion.row, reduceMotion)) { showsLast.toggle() } } label: {
        HStack(spacing: 4) {
          Text("What the last check found").look(PhoneText.note)
          SerenityIconView(.down, size: 16).rotationEffect(.degrees(showsLast ? 180 : 0))
        }
        .foregroundStyle(PhoneLook.dim)
        .frame(minHeight: 44)
        .contentShape(Rectangle())
      }
      .buttonStyle(.plain)
      if showsLast { ForEach(lines, id: \.self) { Text($0).look(PhoneText.detail).foregroundStyle(PhoneLook.dim).fixedSize(horizontal: false, vertical: true).textSelection(.enabled).padding(.bottom, 4) } }
    }
  }
}

// MARK: - App lock

private struct PhoneLockSettings: View {
  @EnvironmentObject private var appState: AppState
  @State private var password = ""
  @State private var again = ""
  @State private var problem: String?

  /// Turned on, but without a password yet.
  private var needsPassword: Bool { appState.settings.localLockEnabled && appState.localLockStatus == .disabled }

  var body: some View {
    VStack(alignment: .leading, spacing: 0) {
      PhoneSettingSwitch(title: "Lock Serenity", note: needsPassword ? "Choose a password to finish" : "Asks before it shows anything", isFirst: true, isOn: Binding(get: { appState.settings.localLockEnabled }, set: { on in
        if on { appState.settings.localLockEnabled = true } else {
          Task {
            await appState.handleLocalLockToggle(false)
            (password, again, problem) = ("", "", nil)
          }
        }
      }))
      if needsPassword { choosing } else if appState.settings.localLockEnabled {
        PhoneSettingRow(title: "Open with Face ID or passcode", note: biometrics.note, noteIsProblem: !biometrics.works) { Text(biometrics.works ? "On" : "Not possible").look(PhoneText.note).foregroundStyle(PhoneLook.dim) }
        PhoneSettingRow(title: "Lock now") { Button("Lock") { Task { await appState.lockAppNow() } }.buttonStyle(PhoneChoiceStyle(isOn: false)) }
      }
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
      PhoneSecretField(prompt: "A password", text: $password, content: nil)
      PhoneSecretField(prompt: "The same again", text: $again, content: nil)
      if let problem { Text(problem).look(PhoneText.note).foregroundStyle(PhoneLook.late) }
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
      .buttonStyle(PhoneLightStyle())
    }
    .padding(.vertical, 10)
  }
}
#endif
