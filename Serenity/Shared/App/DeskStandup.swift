import SwiftUI

/// The stand-up: what happened on the left, and on the right the words made of it.
struct DeskStandupPage: View {
  @EnvironmentObject private var appState: AppState
  @EnvironmentObject private var desk: DeskModel
  @Environment(\.accessibilityReduceMotion) private var reduceMotion
  @State private var pastes = false
  @State private var typed: [StandupColumn: String] = [:]
  @State private var showsAdded = false
  @State private var openOld: String?
  @State private var over: StandupColumn?
  @State private var width: CGFloat = 780
  @State private var listHeight: CGFloat = 0
  @State private var boxHeight: CGFloat = 0

  private func calm(_ animation: Animation) -> Animation? { SerenityLook.Motion.calm(animation, reduceMotion) }

  var body: some View {
    let words = appState.standupWords(), board = appState.standupBoard, isWide = width >= 640
    DeskPlainPage {
      DeskHeader(title: "Stand-up", line: subtitle(board), figureLine: words == nil ? "" : pastes ? "To read" : "Out loud", figure: words.map { "\($0.spokenSeconds)" } ?? "", unit: words == nil ? "" : "sec") { EmptyView() }
      let layout = isWide ? AnyLayout(HStackLayout(alignment: .top, spacing: 34)) : AnyLayout(VStackLayout(alignment: .leading, spacing: 22))
      layout {
        VStack(alignment: .leading, spacing: 0) {
          if let board {
            ForEach([StandupColumn.since, .today, .blocked, .leftOut]) { column in list(column, board) }
          }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .onGeometryChange(for: CGFloat.self) { $0.size.height } action: { listHeight = $0 }
        .layoutPriority(isWide ? 0 : -1)
        box(words, isGathering: board == nil, isWide: isWide)
      }
      .padding(.top, 22)
      if !appState.standups.isEmpty {
        DeskHeading("Earlier")
        earlier
      }
    }
    .onGeometryChange(for: CGFloat.self) { $0.size.width - 2 * DeskPage.edge } action: { width = $0 }
    .task {
      await appState.refreshAIWorkflows()
      await appState.refreshCoreWorkflowData()
    }
    .task(id: appState.tasks.map(\.updatedAt).max()) { await appState.prepareStandup() }
  }

  /// Beside a long list the words stay in sight while it scrolls.
  private func box(_ words: StandupScript?, isGathering: Bool, isWide: Bool) -> some View {
    let room = isWide ? max(0, listHeight - boxHeight) : 0
    return DeskStandupBox(words: words, isGathering: isGathering, pastes: $pastes)
      .frame(width: isWide ? 356 : nil)
      .onGeometryChange(for: CGFloat.self) { $0.size.height } action: { boxHeight = $0 }
      .visualEffect { content, space in content.offset(y: min(max(0, 12 - space.frame(in: .named(DeskPage.space)).minY), room)) }
  }

  private func subtitle(_ board: StandupBoard?) -> String {
    let when = appState.nextStandup().map { AppState.standupTime($0) }.map { $0.prefix(1).uppercased() + $0.dropFirst() }
    let long = board?.window.anchor == .capped ? "The last two weeks, since your last one was longer ago." : nil
    let parts = [when, long].compactMap { $0 }
    return parts.isEmpty ? "What happened since the last one, and what is next" : parts.joined(separator: ". ")
  }

  // MARK: The list

  private func name(_ column: StandupColumn, _ board: StandupBoard) -> String {
    switch column {
    case .since: StandupDateText.windowLabel(board.window, now: Date())
    case .today: appState.nextStandup().map { DeskClock.day($0) } ?? "Today"
    case .blocked: "Blocked on"
    case .leftOut: "Leaving out"
    }
  }

  @ViewBuilder
  private func list(_ column: StandupColumn, _ board: StandupBoard) -> some View {
    let cards = board.sayable(column), added = column == .since ? board.onlyAdded() : []
    if column != .leftOut || !cards.isEmpty {
      VStack(alignment: .leading, spacing: 0) {
        HStack(spacing: 8) {
          Text(verbatim: name(column, board)).foregroundStyle(DeskLook.mid).accessibilityAddTraits(.isHeader)
          if !cards.isEmpty { Text("\(cards.count)").foregroundStyle(DeskLook.dim) }
          Spacer(minLength: 0)
          if column == .since, appState.standupBoardEdited || appState.standupScript != nil {
            Button("Start over") { Task { await appState.startStandupOver() } }.buttonStyle(DeskQuietStyle(look: .faint, height: 28, padding: 8)).help("Forgets what you moved, added and rewrote")
          }
        }
        .look(DeskText.nav)
        .frame(height: 30)
        ForEach(cards) { card in row(card, column, board) }
        if !added.isEmpty {
          Button { withAnimation(calm(SerenityLook.Motion.ease(0.36))) { showsAdded.toggle() } } label: {
            HStack(spacing: 6) {
              Text(added.count == 1 ? "One more was only added" : "\(added.count) more were only added")
              SerenityIconView(.down, size: 15).rotationEffect(.degrees(showsAdded ? 0 : -90))
            }
          }
          .buttonStyle(DeskQuietStyle(look: .faint, height: 32, padding: 0, text: DeskText.detail))
          if showsAdded { ForEach(added) { card in row(card, column, board) } }
        }
        if column != .leftOut { field(column, board) }
      }
      .padding(.bottom, 12)
      .background(over == column ? DeskLook.selected : .clear, in: RoundedRectangle(cornerRadius: 10, style: .continuous).inset(by: -12))
      .dropDestination(for: String.self) { ids, _ in
        guard let id = ids.first, board.cards.contains(where: { $0.id == id && $0.column != column }) else { return false }
        move(id, to: column)
        return true
      } isTargeted: { isOver in
        if isOver { over = column } else if over == column { over = nil }
      }
      .animation(.easeOut(duration: 0.15), value: over)
    }
  }

  private func row(_ card: StandupCard, _ column: StandupColumn, _ board: StandupBoard) -> some View {
    let targets = [StandupColumn.since, .today, .blocked, .leftOut].filter { $0 != column }.map { ($0, name($0, board)) }
    return DeskStandupRow(card: card, column: column, targets: targets, move: { move(card.id, to: $0) }, remove: { change { appState.removeStandupCard(id: card.id) } })
      .transition(.opacity)
  }

  private func move(_ id: String, to column: StandupColumn) { change { appState.moveStandupCard(id: id, to: column) } }

  /// A change to the list writes the words again.
  private func change(_ change: @escaping () -> Void) {
    desk.menu = nil
    withAnimation(calm(SerenityLook.Motion.ease(0.42))) { appState.rewriteStandup(change) }
  }

  private func field(_ column: StandupColumn, _ board: StandupBoard) -> some View {
    let day = name(.today, board), id = DeskFieldID.own("standup-\(column.rawValue)")
    let prompt = switch column {
    case .since: "Something else you did"
    case .today: "Something else for \(["Today", "Tomorrow"].contains(day) ? day.lowercased() : day)"
    default: "What are you waiting for?"
    }
    return HStack(spacing: 8) {
      SerenityIconView(.plus, size: 15).foregroundStyle(desk.focus == id ? DeskLook.ink : DeskLook.dim)
      DeskField(id: id, text: Binding(get: { typed[column] ?? "" }, set: { typed[column] = $0 }), focus: $desk.focus, placeholder: prompt, key: { key in
        guard key == .enter else { return false }
        let words = (typed[column] ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
        if !words.isEmpty {
          change { appState.addStandupCard(title: words.prefix(1).uppercased() + words.dropFirst(), to: column) }
          typed[column] = ""
        }
        return true
      })
    }
    .frame(minHeight: 32)
    .contentShape(Rectangle())
    .onTapGesture { desk.focus = id }
  }

  // MARK: Earlier ones

  private var earlier: some View {
    let old = Array(appState.standups.sorted { $0.generatedAt > $1.generatedAt }.prefix(10))
    return VStack(spacing: 0) {
      ForEach(old) { standup in
        DeskOlderRow(title: DeskClock.long(standup.generatedAt), preview: standup.spoken.replacingOccurrences(of: "\n", with: " "), isOpen: openOld == standup.id, isFirst: standup.id == old.first?.id) {
          withAnimation(calm(SerenityLook.Motion.ease(0.3))) { openOld = openOld == standup.id ? nil : standup.id }
        } content: {
          Text(verbatim: standup.spoken).look(DeskText.body).lineSpacing(5.5).foregroundStyle(DeskLook.mid).textSelection(.enabled).frame(maxWidth: 560, alignment: .leading)
          HStack(spacing: 0) {
            Button("Copy") { copy(standup.spoken) }
            Button("Copy to paste") { copy(standup.paste) }
            Button("Delete") { Task { await appState.deleteStandupWithUndo(standup) } }
          }
          .buttonStyle(DeskQuietStyle())
          .padding(.leading, -12)
          .padding(.top, 8)
        }
      }
    }
  }

  private func copy(_ text: String) {
    StandupClipboard.copy(text)
    appState.showToast("Copied")
  }
}

private struct DeskStandupRow: View {
  let card: StandupCard
  let column: StandupColumn
  let targets: [(StandupColumn, String)]
  let move: (StandupColumn) -> Void
  let remove: () -> Void
  @EnvironmentObject private var desk: DeskModel
#if os(macOS)
  @State private var isOver = false
#else
  // Nothing hovers on the iPad, so the buttons are simply there.
  @State private var isOver = true
#endif

  var body: some View {
    let menu = "standup-\(card.id)", isActive = isOver || desk.menu?.id == menu
    HStack(alignment: .top, spacing: 12) {
      VStack(alignment: .leading, spacing: 0) {
        Text(verbatim: card.title).look(DeskText.row).lineSpacing(2.6).foregroundStyle(column == .leftOut ? DeskLook.dim : DeskLook.ink).frame(minHeight: 20)
        Text(verbatim: why).look(DeskText.detail).foregroundStyle(DeskLook.dim).lineLimit(2).frame(minHeight: 19)
      }
      .fixedSize(horizontal: false, vertical: true)
      .frame(maxWidth: .infinity, alignment: .leading)
      .accessibilityElement(children: .combine)
      HStack(spacing: 2) {
        DeskChip(id: menu, text: "Move", width: 170) {
          VStack(spacing: 0) { ForEach(targets, id: \.0) { target, name in DeskMenuRow(title: name) { move(target) } } }
        }
        if card.source == .manual {
          DeskIconButton(icon: .bin, label: "Remove", size: 28, iconSize: 15, action: remove)
        } else if column != .leftOut {
          DeskIconButton(icon: .close, label: "Leave out", size: 28, iconSize: 14) { move(.leftOut) }
        }
      }
      .opacity(isActive ? 1 : 0)
      .padding(.top, 2)
    }
    .padding(EdgeInsets(top: 7, leading: 12, bottom: 7, trailing: 8))
    .background(isActive && !Self.isTouch ? DeskLook.hover : .clear, in: RoundedRectangle(cornerRadius: 9, style: .continuous))
    .contentShape(Rectangle())
    .onHover { if !Self.isTouch { desk.hot.over(card.id, $0) } }
    .onReceive(desk.hot.$id) { if !Self.isTouch { isOver = $0 == card.id } }
    .animation(.easeOut(duration: 0.12), value: isActive)
    .draggable(card.id) {
      Text(verbatim: card.title).look(DeskText.style(14, .medium)).foregroundStyle(DeskLook.panel).lineLimit(1).padding(.horizontal, 12).frame(height: 32)
        .background(DeskLook.ink, in: RoundedRectangle(cornerRadius: 8, style: .continuous))
    }
    .contextMenu {
      ForEach(targets, id: \.0) { target, name in Button("Move to \(name)") { move(target) } }
      Button("Remove", role: .destructive, action: remove)
    }
    .padding(.horizontal, -12)
  }

  private static let isTouch: Bool = {
#if os(iOS)
    true
#else
    false
#endif
  }()

  private var why: String {
    let fact = card.source == .manual || card.source == .guessed ? [card.source == .guessed ? card.fact : nil, card.source.label].compactMap { $0 }.joined(separator: ". ") : card.fact
    // Said the same way last time, it is not worth saying again.
    guard let last = card.saidLast, last.caseInsensitiveCompare(card.fact) != .orderedSame else { return fact }
    return "\(fact). Last time: \(last.prefix(1).lowercased() + last.dropFirst())"
  }
}

// MARK: - The words

private struct DeskStandupBox: View {
  let words: StandupScript?
  let isGathering: Bool
  @Binding var pastes: Bool
  @EnvironmentObject private var appState: AppState
  @EnvironmentObject private var desk: DeskModel
  @Environment(\.accessibilityReduceMotion) private var reduceMotion
  /// The text while it is changed by hand.
  @State private var edited: String?
  /// A format in one's own words, while it is written.
  @State private var ownFormat: String?
  @State private var onlyToday = false
  @State private var ask = ""
  @State private var remembers = false
  @State private var showsFolded = false

  private static let textField = DeskFieldID.own("standup-words"), askField = DeskFieldID.own("standup-ask"), formatField = DeskFieldID.own("standup-format")
  private var hasAI: Bool { appState.defaultQuickCaptureCredentialID != nil }
  private var isWorking: Bool { appState.standupIsWriting || appState.standupIsRevising }

  var body: some View {
    VStack(alignment: .leading, spacing: 0) {
      if ownFormat != nil { format } else { said }
    }
    .padding(EdgeInsets(top: 14, leading: 16, bottom: 14, trailing: 16))
    .frame(maxWidth: .infinity, alignment: .leading)
    .background(DeskLook.raised, in: RoundedRectangle(cornerRadius: 13, style: .continuous))
    .animation(SerenityLook.Motion.calm(SerenityLook.Motion.ease(0.32), reduceMotion), value: showsAsking)
  }

  private var showsAsking: Bool { desk.focus == Self.askField || !ask.isEmpty }

  @ViewBuilder
  private var said: some View {
    HStack(spacing: 8) {
      DeskSegments(choices: [("Out loud", false), ("To paste", true)], selected: pastes) { (pastes, edited) = ($0, nil) }
      Spacer(minLength: 0)
      DeskMenuWord(id: "standup-format", text: appState.standupFormatName, width: 222) {
        VStack(spacing: 0) {
          ForEach(StandupWriter.presets) { preset in
            DeskMenuRow(title: preset.title, isChosen: preset.instruction == appState.aiSettings.resolvedStandupFormat) { use(preset.instruction) }
          }
          DeskMenuRow(title: "In your own words", isChosen: !StandupWriter.presets.contains { $0.instruction == appState.aiSettings.resolvedStandupFormat }) {
            desk.menu = nil
            (ownFormat, onlyToday, edited) = (appState.aiSettings.resolvedStandupFormat, false, nil)
            desk.focus = Self.formatField
          }
        }
      }
    }
    text
      .padding(EdgeInsets(top: 16, leading: 2, bottom: 14, trailing: 2))
      .frame(maxWidth: .infinity, minHeight: 150, alignment: .topLeading)
      .opacity(isWorking ? 0.35 : 1)
      .overlay(alignment: .topLeading) { if isWorking { Text("Writing…").look(DeskText.detail).foregroundStyle(DeskLook.accent).padding(.leading, 2).accessibilityAddTraits(.updatesFrequently) } }
      .animation(SerenityLook.Motion.calm(.easeInOut(duration: 0.4), reduceMotion), value: isWorking)
    if let words, !words.folded.isEmpty, edited == nil { folded(words.folded) }
    HStack(spacing: 4) {
      DeskSegments(choices: StandupLength.allCases.map { ($0.title, $0) }, selected: appState.aiSettings.resolvedStandupLength) { length in
        edited = nil
        let was = appState.aiSettings.resolvedStandupLength
        appState.rewriteStandup { Task { await appState.setStandupLength(length) } } undo: { await appState.setStandupLength(was) }
      }
      Spacer(minLength: 0)
      if edited == nil {
        if appState.standupScript != nil {
          DeskIconButton(icon: .repeats, label: "Put together again from the list", size: 28, iconSize: 15) { appState.rewriteStandup {} }
        }
        Button("Edit") {
          edited = pastes ? words?.paste : words?.spoken
          desk.focus = Self.textField
        }
        .buttonStyle(DeskQuietStyle(look: .faint, padding: 8))
        .disabled(words == nil || isWorking)
      }
    }
    if edited != nil {
      HStack(spacing: 4) {
        Button("Keep my words", action: keep).buttonStyle(DeskQuietStyle(look: .strong, padding: 14))
        Button("Cancel") { edited = nil }.buttonStyle(DeskQuietStyle(look: .faint))
      }
      .padding(.top, 12)
    } else {
      if hasAI { asking }
      foot
    }
  }

  private func use(_ format: String) {
    desk.menu = nil
    edited = nil
    let was = appState.aiSettings.resolvedStandupFormat
    appState.rewriteStandup { Task { await appState.setStandupFormat(format) } } undo: { await appState.setStandupFormat(was) }
  }

  // MARK: The text

  @ViewBuilder
  private var text: some View {
    let style = DeskText.style(pastes ? 15 : 16.5, tracking: -0.011)
    if edited != nil {
      DeskField(id: Self.textField, text: Binding(get: { edited ?? "" }, set: { edited = $0 }), focus: $desk.focus, placeholder: "Your stand-up", style: style, lineHeight: pastes ? 23 : 26)
    } else if let words {
      if pastes, !words.sections.isEmpty { parts(words.sections, style) } else { paragraphs(pastes ? words.paste : words.spoken, style) }
    } else {
      Text(isGathering ? "Gathering what happened since your last one." : "Nothing to say yet. Finish something, or put it back from Leaving out.").look(style).lineSpacing(6).foregroundStyle(DeskLook.dim)
    }
  }

  private func paragraphs(_ text: String, _ style: SerenityLook.TextStyle) -> some View {
    VStack(alignment: .leading, spacing: 16) {
      ForEach(Array(text.components(separatedBy: "\n\n").enumerated()), id: \.element) { i, line in
        Text(verbatim: line).look(style).lineSpacing(6.3).fixedSize(horizontal: false, vertical: true).modifier(DeskClearing(place: i))
      }
    }
    .foregroundStyle(DeskLook.ink)
    .textSelection(.enabled)
  }

  private func parts(_ sections: [StandupSection], _ style: SerenityLook.TextStyle) -> some View {
    VStack(alignment: .leading, spacing: 14) {
      ForEach(Array(sections.enumerated()), id: \.offset) { i, section in
        VStack(alignment: .leading, spacing: 5) {
          let heading = [section.label, section.title].filter { !$0.isEmpty }.joined(separator: ", ")
          if !heading.isEmpty { Text(verbatim: heading).look(DeskText.detail).foregroundStyle(DeskLook.dim) }
          ForEach(Array(section.body.split(separator: "\n").enumerated()), id: \.offset) { _, raw in
            let line = raw.trimmingCharacters(in: .whitespaces), isPoint = line.hasPrefix("- ") || line.hasPrefix("• ")
            HStack(alignment: .firstTextBaseline, spacing: 8) {
              if isPoint { Text("•").foregroundStyle(DeskLook.dim).accessibilityHidden(true) }
              Text(verbatim: isPoint ? String(line.dropFirst(2)) : line).fixedSize(horizontal: false, vertical: true)
            }
            .look(style)
          }
        }
        .modifier(DeskClearing(place: i))
      }
    }
    .foregroundStyle(DeskLook.ink)
    .textSelection(.enabled)
  }

  private func folded(_ lines: [String]) -> some View {
    VStack(alignment: .leading, spacing: 4) {
      Button { withAnimation(SerenityLook.Motion.calm(SerenityLook.Motion.ease(0.3), reduceMotion)) { showsFolded.toggle() } } label: {
        HStack(spacing: 6) {
          Text(lines.count == 1 ? "One detail left out" : "\(lines.count) details left out")
          SerenityIconView(.down, size: 15).rotationEffect(.degrees(showsFolded ? 0 : -90))
        }
      }
      .buttonStyle(DeskQuietStyle(look: .faint, padding: 0, text: DeskText.detail))
      if showsFolded { ForEach(Array(lines.enumerated()), id: \.offset) { Text(verbatim: $0.element).look(DeskText.detail).foregroundStyle(DeskLook.mid).fixedSize(horizontal: false, vertical: true) } }
    }
    .padding(.horizontal, 2)
    .padding(.bottom, 10)
  }

  // MARK: Asking and keeping

  @ViewBuilder
  private var asking: some View {
    DeskRingField(id: Self.askField, placeholder: "Ask for a change, like shorter", text: $ask, height: 36, trailing: 38) { send(ask) }
      .overlay(alignment: .trailing) {
        Button { send(ask) } label: { SerenityIconView(.tomorrow, size: 16).rotationEffect(.degrees(-90)) }
          .buttonStyle(DeskQuietStyle(height: 28, padding: 6)).padding(.trailing, 4).accessibilityLabel("Change it").help("Change it")
      }
      .disabled(words == nil || isWorking)
      .padding(.top, 12)
    if showsAsking {
      SerenityFlowLayout(spacing: 2) {
        ForEach(StandupWriter.reviseSuggestions, id: \.self) { idea in DeskFilter(name: idea, isOn: false) { send(idea) } }
      }
      .padding(EdgeInsets(top: 8, leading: -9, bottom: 0, trailing: 0))
      HStack {
        Text("Ask this every time").look(DeskText.detail).foregroundStyle(DeskLook.dim).accessibilityHidden(true)
        Spacer()
        DeskSwitch(name: "Ask this every time", isOn: remembers) { remembers = $0 }
      }
      .frame(minHeight: 34)
    } else if !appState.standupWrittenByModel {
      Button("Or have all of it written for you") { Task { await appState.writeStandup() } }
        .buttonStyle(DeskQuietStyle(look: .faint, padding: 2, text: DeskText.detail)).disabled(words == nil || isWorking).padding(.top, 4)
    }
  }

  private var foot: some View {
    HStack(spacing: 2) {
      Button("Copy") {
        guard let words else { return }
        StandupClipboard.copy(pastes ? words.paste : words.spoken)
        appState.showToast("Copied")
      }
      .buttonStyle(DeskQuietStyle(look: .strong, padding: 14))
      Button("Save") { Task { await appState.saveStandupWords() } }.buttonStyle(DeskQuietStyle(look: .faint))
      Spacer(minLength: 0)
      Text("In the journal too").look(DeskText.detail).foregroundStyle(DeskLook.dim).padding(.trailing, 9).accessibilityHidden(true)
      DeskSwitch(name: "In the journal too", isOn: appState.standupSaveToJournal) { appState.standupSaveToJournal = $0 }
    }
    .lineLimit(1)
    .disabled(words == nil || isWorking)
    .padding(.top, 12)
  }

  private func send(_ text: String) {
    let asked = text.trimmingCharacters(in: .whitespacesAndNewlines), remember = remembers
    guard !asked.isEmpty else { return desk.focus = Self.askField }
    desk.focus = nil
    Task {
      await appState.askForStandupChange(asked, remember: remember)
      (ask, remembers) = ("", false)
    }
  }

  private func keep() {
    let typed = (edited ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
    edited = nil
    desk.focus = nil
    guard var script = words, !typed.isEmpty else { return }
    if pastes { (script.paste, script.sections) = (typed, []) } else { script.spoken = typed }
    appState.keepStandupWords(script)
  }

  // MARK: A format of one's own

  @ViewBuilder
  private var format: some View {
    let text = (ownFormat ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
    Text("How your team does it").look(DeskText.style(15, .medium)).foregroundStyle(DeskLook.ink).accessibilityAddTraits(.isHeader)
    Text("In your own words, or paste one that went well and say “like this one”. It changes how it sounds, not what is gathered.")
      .look(DeskText.detail).lineSpacing(3).foregroundStyle(DeskLook.dim).fixedSize(horizontal: false, vertical: true).padding(.top, 4)
    DeskRingField(id: Self.formatField, placeholder: "Lead with what shipped. Keep it under a minute.", text: Binding(get: { ownFormat ?? "" }, set: { ownFormat = $0 }), minLines: 5).padding(.top, 14)
    if hasAI {
      HStack {
        Text("Only for today").look(DeskText.body).foregroundStyle(DeskLook.ink).accessibilityHidden(true)
        Spacer()
        DeskSwitch(name: "Only for today", isOn: onlyToday) { onlyToday = $0 }
      }
      .frame(minHeight: 46)
    } else {
      Text("Your own words need an AI provider. Without one the stand-up is put together in the classic order.")
        .look(DeskText.detail).lineSpacing(3).foregroundStyle(DeskLook.dim).fixedSize(horizontal: false, vertical: true).padding(.vertical, 12)
    }
    HStack(spacing: 4) {
      Button(onlyToday ? "Use it today" : "Save") { saveFormat(text) }.buttonStyle(DeskQuietStyle(look: .strong, padding: 14)).disabled(text.isEmpty)
      Button("Cancel") { ownFormat = nil }.buttonStyle(DeskQuietStyle(look: .faint))
    }
  }

  private func saveFormat(_ text: String) {
    let onlyToday = onlyToday, isOwn = !StandupWriter.presets.contains { $0.instruction == text }
    ownFormat = nil
    desk.focus = nil
    if !onlyToday { use(text) }
    guard hasAI, onlyToday || isOwn else { return }
    Task { await appState.writeStandup(instructionOverride: text) }
  }
}

/// New words come into focus one after another.
private struct DeskClearing: ViewModifier {
  let place: Int
  @Environment(\.accessibilityReduceMotion) private var reduceMotion
  @State private var isClear = false

  func body(content: Content) -> some View {
    let isShown = isClear || reduceMotion
    content.blur(radius: isShown ? 0 : 5).opacity(isShown ? 1 : 0)
      .onAppear { withAnimation(SerenityLook.Motion.calm(.easeOut(duration: 0.62).delay(0.16 + Double(place) * 0.16), reduceMotion)) { isClear = true } }
  }
}
