#if os(iOS)
import SwiftUI

/// The stand-up: the words, everything that can be asked of them, and the list they come from.
struct PhoneStandupPage: View {
  @EnvironmentObject private var appState: AppState
  @Environment(\.accessibilityReduceMotion) private var reduceMotion
  @State private var openOld: String?
  @State private var adding: StandupColumn?
  @State private var typed = ""
  @State private var showsAdded = false
  @State private var blocker = ""
  @FocusState private var focus: Field?

  private enum Field { case add, blocker }

  var body: some View {
    let words = appState.standupWords(), board = appState.standupBoard
    PhonePageBody(title: "Stand-up", figure: words.map { ("\($0.spokenSeconds)", "sec") }) {
      Text(subtitle(board)).look(PhoneText.body).foregroundStyle(PhoneLook.dim).fixedSize(horizontal: false, vertical: true).padding(.top, -8).padding(.bottom, 16)
      PhoneStandupBox(words: words, isGathering: board == nil).padding(.horizontal, -8)
      if let board {
        ForEach([StandupColumn.since, .today, .blocked, .leftOut]) { column in list(column, board) }
      }
      if !appState.standups.isEmpty {
        PhonePageHeading("Earlier")
        earlier
      }
    }
    .refreshable {
      await appState.refreshCoreWorkflowData()
      await appState.prepareStandup()
    }
    .task(id: appState.tasks.map(\.updatedAt).max()) { await appState.prepareStandup() }
  }

  private func subtitle(_ board: StandupBoard?) -> String {
    let when = appState.nextStandup().map { AppState.standupTime($0) }
    let long = board?.window.anchor == .capped ? "The last two weeks, since your last one was longer ago." : nil
    let parts = [when.map { $0.prefix(1).uppercased() + $0.dropFirst() }, long].compactMap { $0 }
    return parts.isEmpty ? "What happened since the last one, and what is next" : parts.joined(separator: ". ")
  }

  // MARK: The list

  private func name(_ column: StandupColumn, _ board: StandupBoard) -> String {
    switch column {
    case .since: StandupDateText.windowLabel(board.window, now: Date())
    case .today: appState.nextStandup().map { PhoneClock.day($0) } ?? "Today"
    case .blocked: "Blocked on"
    case .leftOut: "Leaving out"
    }
  }

  @ViewBuilder
  private func list(_ column: StandupColumn, _ board: StandupBoard) -> some View {
    let cards = board.sayable(column), added = column == .since ? board.onlyAdded() : []
    if column != .leftOut || !cards.isEmpty {
      HStack {
        PhonePageHeading(name(column, board))
        if column == .since || column == .today {
          PhoneIconButton(icon: .plus, label: "Add to \(name(column, board))") {
            withAnimation(SerenityLook.Motion.calm(SerenityLook.Motion.row, reduceMotion)) { adding = adding == column ? nil : column }
            focus = .add
          }
          .padding(.trailing, -10)
          .padding(.top, 12)
        }
      }
      VStack(spacing: 0) {
        ForEach(cards) { card in row(card, column, board, isLast: card.id == cards.last?.id) }
        if cards.isEmpty, column != .blocked, adding != column { Text("Nothing here").look(PhoneText.note).foregroundStyle(PhoneLook.dim).frame(maxWidth: .infinity, minHeight: 44, alignment: .leading) }
        if !added.isEmpty {
          Button { withAnimation(SerenityLook.Motion.calm(SerenityLook.Motion.row, reduceMotion)) { showsAdded.toggle() } } label: {
            HStack(spacing: 4) {
              Text(added.count == 1 ? "One more was only added" : "\(added.count) more were only added").look(PhoneText.note)
              SerenityIconView(.down, size: 16).rotationEffect(.degrees(showsAdded ? 180 : 0))
            }
            .foregroundStyle(PhoneLook.dim)
            .frame(maxWidth: .infinity, minHeight: 44, alignment: .leading)
            .contentShape(Rectangle())
          }
          .buttonStyle(.plain)
          if showsAdded { ForEach(added) { card in row(card, column, board, isLast: card.id == added.last?.id) } }
        }
        if adding == column { field("What was it?", $typed, .add, to: column).padding(.top, 8) }
        if column == .blocked { field("What are you waiting for?", $blocker, .blocker, to: .blocked).padding(.top, 8) }
      }
    }
  }

  private func row(_ card: StandupCard, _ column: StandupColumn, _ board: StandupBoard, isLast: Bool) -> some View {
    HStack(spacing: 12) {
      VStack(alignment: .leading, spacing: 1) {
        Text(card.title).look(column == .leftOut ? PhoneText.body : PhoneText.row).foregroundStyle(column == .leftOut ? PhoneLook.dim : PhoneLook.ink)
        Text(why(card)).look(PhoneText.detail).foregroundStyle(PhoneLook.dim).lineLimit(3)
      }
      .fixedSize(horizontal: false, vertical: true)
      .padding(.vertical, 9)
      .frame(maxWidth: .infinity, alignment: .leading)
      .accessibilityElement(children: .combine)
      Menu {
        ForEach([StandupColumn.since, .today, .blocked, .leftOut].filter { $0 != column }) { target in
          Button(target == .today ? "Plan for \(name(.today, board).lowercasedDay)" : name(target, board)) { change { appState.moveStandupCard(id: card.id, to: target) } }
        }
        Button("Remove", role: .destructive) { change { appState.removeStandupCard(id: card.id) } }
      } label: { PhonePill("Move") }
        .accessibilityLabel("Move \(card.title)")
    }
    .frame(minHeight: 60)
    .overlay(alignment: .bottom) { if !isLast { PhoneLook.hairline.frame(height: 1) } }
  }

  private func why(_ card: StandupCard) -> String {
    let fact = card.source == .manual || card.source == .guessed ? [card.source == .guessed ? card.fact : nil, card.source.label].compactMap { $0 }.joined(separator: ". ") : card.fact
    guard let last = card.saidLast else { return fact }
    return "\(fact). Last time: \(last.prefix(1).lowercased() + last.dropFirst())"
  }

  private func field(_ prompt: String, _ text: Binding<String>, _ field: Field, to column: StandupColumn) -> some View {
    func add() {
      let typed = text.wrappedValue.trimmingCharacters(in: .whitespacesAndNewlines)
      guard !typed.isEmpty else { return focus = field }
      change { appState.addStandupCard(title: typed.prefix(1).uppercased() + typed.dropFirst(), to: column) }
      text.wrappedValue = ""
      if field == .add { adding = nil }
    }
    return HStack(spacing: 8) {
      PhoneRingField(prompt: prompt, text: text).focused($focus, equals: field).submitLabel(.done).onSubmit(add)
      Button("Add", action: add).buttonStyle(PhoneLightStyle())
    }
  }

  /// A change to the list writes the words again.
  private func change(_ change: @escaping () -> Void) {
    withAnimation(SerenityLook.Motion.calm(SerenityLook.Motion.row, reduceMotion)) { appState.rewriteStandup(change) }
  }

  // MARK: Earlier ones

  private var earlier: some View {
    let old = Array(appState.standups.sorted { $0.generatedAt > $1.generatedAt }.prefix(10))
    return VStack(spacing: 0) {
      ForEach(old) { standup in
        PhoneOlderRow(title: standup.generatedAt.formatted(.dateTime.weekday(.wide).day().month(.wide)), preview: standup.spoken.replacingOccurrences(of: "\n", with: " "), isOpen: openOld == standup.id, isFirst: standup.id == old.first?.id) {
          withAnimation(SerenityLook.Motion.calm(SerenityLook.Motion.row, reduceMotion)) { openOld = openOld == standup.id ? nil : standup.id }
        } content: {
          Text(standup.spoken).look(SerenityLook.TextStyle(size: 16, scalesWith: .callout)).lineSpacing(5).foregroundStyle(PhoneLook.ink.opacity(0.74)).textSelection(.enabled)
          HStack(spacing: 0) {
            Button("Copy") { copy(standup.spoken) }
            Button("Copy to paste") { copy(standup.paste) }
            Button("Delete") { Task { await appState.deleteStandupWithUndo(standup) } }
          }
          .buttonStyle(PhoneQuietStyle())
          .padding(.horizontal, -12)
          .padding(.top, 4)
        }
      }
    }
  }

  private func copy(_ text: String) {
    StandupClipboard.copy(text)
    PhoneHaptics.success()
    appState.showToast("Copied")
  }
}

private extension String {
  /// "Tomorrow" in the middle of a line; "Thu 31" stays.
  var lowercasedDay: String { ["Today", "Tomorrow"].contains(self) ? lowercased() : self }
}

// MARK: - The words

private struct PhoneStandupBox: View {
  @EnvironmentObject private var appState: AppState
  @EnvironmentObject private var sheets: PhoneSheets
  @Environment(\.accessibilityReduceMotion) private var reduceMotion
  let words: StandupScript?
  let isGathering: Bool
  @State private var pastes = false
  /// The text while it is changed by hand.
  @State private var edited: String?
  @State private var ask = ""
  @State private var remembers = false
  @State private var showsFolded = false
  @FocusState private var focus: Field?
  @Environment(\.dynamicTypeSize) private var typeSize

  private enum Field { case text, ask }

  private var hasAI: Bool { appState.defaultQuickCaptureCredentialID != nil }
  private var isWorking: Bool { appState.standupIsWriting || appState.standupIsRevising }

  var body: some View {
    VStack(alignment: .leading, spacing: 0) {
      PhoneBeside {
        PhoneSegments(choices: [("Out loud", false), ("To paste", true)], selected: pastes) { paste in
          (pastes, edited) = (paste, nil)
        }
        .frame(maxWidth: typeSize.isAccessibilitySize ? .infinity : 184)
        Spacer(minLength: 0)
        format
      }
      text
        .padding(EdgeInsets(top: 18, leading: 4, bottom: 16, trailing: 4))
        .frame(maxWidth: .infinity, minHeight: 120, alignment: .topLeading)
        .opacity(isWorking ? 0.35 : 1)
        .overlay(alignment: .topLeading) { if isWorking { Text("Writing…").look(PhoneText.note).foregroundStyle(PhoneLook.sun).padding(.leading, 4).accessibilityAddTraits(.updatesFrequently) } }
        .animation(SerenityLook.Motion.calm(.easeInOut(duration: 0.4), reduceMotion), value: isWorking)
      if let words, !words.folded.isEmpty, edited == nil { folded(words.folded) }
      PhoneBeside(spacing: 0) {
        PhoneSegments(choices: StandupLength.allCases.map { ($0.title, $0) }, selected: appState.aiSettings.resolvedStandupLength) { length in
          edited = nil
          let was = appState.aiSettings.resolvedStandupLength
          appState.rewriteStandup { Task { await appState.setStandupLength(length) } } undo: { await appState.setStandupLength(was) }
        }
        .frame(maxWidth: typeSize.isAccessibilitySize ? .infinity : 236)
        Spacer(minLength: 0)
        if edited == nil {
          if appState.standupScript != nil {
            Button("Start again") { appState.rewriteStandup {} }.buttonStyle(PhoneQuietStyle()).padding(.trailing, -6)
          }
          Button("Edit") {
            edited = pastes ? words?.paste : words?.spoken
            focus = .text
          }
          .buttonStyle(PhoneQuietStyle())
          .disabled(words == nil || isWorking)
        }
      }
      if edited != nil {
        HStack(spacing: 4) {
          Button("Keep my words", action: keep).buttonStyle(PhoneLightStyle())
          Button("Cancel") { edited = nil }.buttonStyle(PhoneQuietStyle())
        }
        .padding(.top, 8)
      } else {
        if hasAI { asking }
        foot
      }
    }
    .padding(EdgeInsets(top: 14, leading: 16, bottom: 12, trailing: 16))
    .modifier(PhoneOpenCard(isOpen: true))
  }

  private var format: some View {
    Menu {
      Picker("Format", selection: Binding(get: { appState.aiSettings.resolvedStandupFormat }, set: { format in
        edited = nil
        let was = appState.aiSettings.resolvedStandupFormat
        appState.rewriteStandup { Task { await appState.setStandupFormat(format) } } undo: { await appState.setStandupFormat(was) }
      })) {
        ForEach(StandupWriter.presets) { Text($0.title).tag($0.instruction) }
      }
      Button("Say it in your own words") { sheets.open(.standupFormat(appState.aiSettings.resolvedStandupFormat)) }
    } label: { PhonePill(appState.standupFormatName, isPlain: true) }
      .accessibilityLabel("Format, \(appState.standupFormatName)")
  }

  // MARK: The text

  @ViewBuilder
  private var text: some View {
    let style = SerenityLook.TextStyle(size: pastes ? 17 : 20, tracking: pastes ? 0 : -0.011, scalesWith: .title3, growth: 2)
    if edited != nil {
      TextField("", text: Binding(get: { edited ?? "" }, set: { edited = $0 }), axis: .vertical)
        .look(style).lineSpacing(5).foregroundStyle(PhoneLook.ink).tint(PhoneLook.sun).focused($focus, equals: .text)
        .accessibilityLabel("Your stand-up")
    } else if let words {
      if pastes, !words.sections.isEmpty { parts(words.sections, style) } else { paragraphs(pastes ? words.paste : words.spoken, style) }
    } else {
      Text(isGathering ? "Gathering what happened since your last one." : "Nothing to say yet. Finish something, or add it below.").look(style).lineSpacing(5).foregroundStyle(PhoneLook.dim)
    }
  }

  private func paragraphs(_ text: String, _ style: SerenityLook.TextStyle) -> some View {
    VStack(alignment: .leading, spacing: 14) {
      ForEach(Array(text.components(separatedBy: "\n\n").enumerated()), id: \.offset) { Text($0.element).look(style).lineSpacing(5).fixedSize(horizontal: false, vertical: true) }
    }
    .foregroundStyle(PhoneLook.ink)
    .textSelection(.enabled)
  }

  private func parts(_ sections: [StandupSection], _ style: SerenityLook.TextStyle) -> some View {
    VStack(alignment: .leading, spacing: 14) {
      ForEach(Array(sections.enumerated()), id: \.offset) { _, section in
        VStack(alignment: .leading, spacing: 5) {
          let heading = [section.label, section.title].filter { !$0.isEmpty }.joined(separator: ", ")
          if !heading.isEmpty { Text(heading).look(PhoneText.note).foregroundStyle(PhoneLook.dim) }
          ForEach(Array(section.body.split(separator: "\n").enumerated()), id: \.offset) { _, raw in
            let line = raw.trimmingCharacters(in: .whitespaces), isPoint = line.hasPrefix("- ") || line.hasPrefix("• ")
            HStack(alignment: .firstTextBaseline, spacing: 9) {
              if isPoint { Text("•").foregroundStyle(PhoneLook.dim).accessibilityHidden(true) }
              Text(isPoint ? String(line.dropFirst(2)) : line).fixedSize(horizontal: false, vertical: true)
            }
            .look(style)
          }
        }
      }
    }
    .foregroundStyle(PhoneLook.ink)
    .textSelection(.enabled)
  }

  private func folded(_ lines: [String]) -> some View {
    VStack(alignment: .leading, spacing: 4) {
      Button { withAnimation(SerenityLook.Motion.calm(SerenityLook.Motion.row, reduceMotion)) { showsFolded.toggle() } } label: {
        HStack(spacing: 4) {
          Text(lines.count == 1 ? "One detail left out" : "\(lines.count) details left out").look(PhoneText.note)
          SerenityIconView(.down, size: 16).rotationEffect(.degrees(showsFolded ? 180 : 0))
        }
        .foregroundStyle(PhoneLook.dim)
        .frame(minHeight: 40)
        .contentShape(Rectangle())
      }
      .buttonStyle(.plain)
      .accessibilityHint(showsFolded ? "Closes" : "Shows them")
      if showsFolded { ForEach(Array(lines.enumerated()), id: \.offset) { Text($0.element).look(PhoneText.note).foregroundStyle(PhoneLook.ink.opacity(0.74)).fixedSize(horizontal: false, vertical: true) } }
    }
    .padding(.horizontal, 4)
    .padding(.top, -10)
    .padding(.bottom, 10)
  }

  // MARK: Asking and keeping

  @ViewBuilder
  private var asking: some View {
    PhoneRingField(prompt: "Ask for a change, like shorter", text: $ask, height: 46, trailing: 50)
      .focused($focus, equals: .ask)
      .submitLabel(.send)
      .onSubmit { send(ask) }
      .overlay(alignment: .trailing) {
        Button { send(ask) } label: {
          SerenityIconView(.tomorrow, size: 19).rotationEffect(.degrees(-90)).foregroundStyle(PhoneLook.background).frame(width: 36, height: 36).background(PhoneLook.ink, in: Circle()).frame(width: 46, height: 46).contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel("Change it")
      }
      .disabled(words == nil || isWorking)
      .padding(.top, 12)
    if focus == .ask || !ask.isEmpty {
      PhoneChoices(choices: StandupWriter.reviseSuggestions.map { ($0, $0) }, selected: nil, edge: 16) { send($0) }.padding(.top, 8)
      HStack {
        Text("Ask this every time").look(PhoneText.note).foregroundStyle(PhoneLook.dim)
        Spacer()
        PhoneSwitch(name: "Ask this every time", isOn: remembers) { remembers = $0 }
      }
      .frame(minHeight: 44)
      .padding(.horizontal, 4)
    } else if !appState.standupWrittenByModel {
      Button("Or have all of it written for you") { Task { await appState.writeStandup() } }.buttonStyle(PhoneQuietStyle()).padding(.leading, -8).disabled(words == nil || isWorking)
    }
  }

  private var foot: some View {
    PhoneBeside(spacing: 2) {
      Button("Copy") {
        guard let words else { return }
        StandupClipboard.copy(pastes ? words.paste : words.spoken)
        PhoneHaptics.success()
        appState.showToast("Copied")
      }
      .buttonStyle(PhoneLightStyle())
      Button("Save") { Task { await appState.saveStandupWords() } }.buttonStyle(PhoneQuietStyle())
      Spacer(minLength: 0)
      Text("In the journal too").look(PhoneText.note).foregroundStyle(PhoneLook.dim).lineLimit(1).minimumScaleFactor(0.8).padding(.trailing, 8).accessibilityHidden(true)
      PhoneSwitch(name: "In the journal too", isOn: appState.standupSaveToJournal) { appState.standupSaveToJournal = $0 }
    }
    .disabled(words == nil || isWorking)
    .padding(.top, 10)
  }

  private func send(_ text: String) {
    let asked = text.trimmingCharacters(in: .whitespacesAndNewlines), remember = remembers
    guard !asked.isEmpty else { return focus = .ask }
    focus = nil
    Task {
      await appState.askForStandupChange(asked, remember: remember)
      (ask, remembers) = ("", false)
    }
  }

  private func keep() {
    let typed = (edited ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
    edited = nil
    guard var script = words, !typed.isEmpty else { return }
    if pastes { (script.paste, script.sections) = (typed, []) } else { script.spoken = typed }
    appState.keepStandupWords(script)
  }
}

// MARK: - A format of one's own

struct PhoneStandupFormatSheet: View {
  @EnvironmentObject private var appState: AppState
  @EnvironmentObject private var sheets: PhoneSheets
  @State private var text: String
  @State private var onlyToday = false
  private let was: String

  init(text: String) {
    was = text
    _text = State(initialValue: text)
  }

  private var hasAI: Bool { appState.defaultQuickCaptureCredentialID != nil }

  var body: some View {
    PhoneSheetFrame {
      VStack(alignment: .leading, spacing: 0) {
        Text("How your team does it").look(PhoneText.sheetTitle).foregroundStyle(PhoneLook.ink).accessibilityAddTraits(.isHeader)
        Text("In your own words, or paste one that went well and say “like this one”. It changes how it sounds, not what is gathered.")
          .look(PhoneText.note).foregroundStyle(PhoneLook.dim).fixedSize(horizontal: false, vertical: true).padding(.top, 6)
        PhoneFormTitle("Start from")
        PhoneChoices(choices: StandupWriter.presets.map { ($0.title, $0.instruction) }, selected: text) { text = $0 }
        PhoneField(prompt: "Lead with what shipped. Keep it under a minute.", text: $text, style: PhoneText.body, lines: 4...14).padding(.vertical, 18)
        if hasAI {
          HStack {
            Text("Only for today").look(PhoneText.body).foregroundStyle(PhoneLook.ink)
            Spacer()
            PhoneSwitch(name: "Only for today", isOn: onlyToday) { onlyToday = $0 }
          }
          .frame(minHeight: 50)
        } else {
          Text("Your own words need an AI provider. Without one the stand-up is put together in the classic order.").look(PhoneText.note).foregroundStyle(PhoneLook.dim).fixedSize(horizontal: false, vertical: true)
        }
      }
    } foot: {
      Button("Cancel") { sheets.leave(appState) }.buttonStyle(PhoneGoStyle(quiet: true, wide: true))
      Button(onlyToday ? "Use it today" : "Save") {
        let (text, onlyToday) = (text, onlyToday)
        sheets.close()
        Task {
          if !onlyToday { await appState.setStandupFormat(text) }
          let isOwn = !StandupWriter.presets.contains { $0.instruction == text }
          if onlyToday || (isOwn && appState.defaultQuickCaptureCredentialID != nil) { await appState.writeStandup(instructionOverride: text) }
        }
      }
      .buttonStyle(PhoneSaveStyle())
      .disabled(text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
    }
    .onAppear { remember() }
    .onChange(of: text) { remember() }
  }

  private func remember() {
    let (was, text) = (was, text)
    sheets.unsaved = { text == was ? nil : .standupFormat(text) }
  }
}
#endif
