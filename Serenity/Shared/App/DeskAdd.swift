import SwiftUI
import UniformTypeIdentifiers

/// The add box: two lines at rest, and more only while it is used.
struct DeskAddBox: View {
  @EnvironmentObject private var appState: AppState
  @EnvironmentObject private var desk: DeskModel
  @ObservedObject var add: DeskAddModel
  /// Off where the box lies on a card of its own.
  var floats = true
  @Environment(\.accessibilityReduceMotion) private var reduceMotion
  @Environment(\.colorScheme) private var scheme
  @State private var isOver = false
  @State private var isDropping = false

  private var isOpen: Bool { desk.focus == .add || add.isInUse || desk.menu?.id.hasPrefix("add") == true }
  private var speaks: Bool { add.voice == .listening || add.voice == .sorting }

  var body: some View {
    VStack(alignment: .leading, spacing: 0) {
      line
      if speaks { Color.clear.frame(height: 86) }
      if isOpen, !speaks { more.transition(.opacity) }
    }
    .background { if add.voice != .off { DeskSilk(recorder: add.recorder, voice: add.voice) } }
    .background { ground }
    .clipShape(RoundedRectangle(cornerRadius: 12, style: .continuous))
    .overlay { edge }
    .shadow(color: .black.opacity(isOpen && floats ? (scheme == .dark ? 0.8 : 0.14) : 0), radius: 16, y: 13)
    .contentShape(RoundedRectangle(cornerRadius: 12, style: .continuous))
    .onTapGesture { if !speaks { desk.focus = .add } }
    .deskHover($isOver)
    .animation(calm(SerenityLook.Motion.ease(0.32)), value: isOpen)
    .animation(calm(SerenityLook.Motion.ease(0.36)), value: speaks)
    .animation(calm(SerenityLook.Motion.ease(0.32)), value: add.things.count)
    .onDrop(of: [.image, .fileURL], isTargeted: $isDropping) { providers in
      add.attach(providers.map { provider in { await CapturePhotoSource.data(from: provider) } })
      return true
    }
    .fileImporter(isPresented: $add.choosesPhotos, allowedContentTypes: [.image], allowsMultipleSelection: true) { result in
      guard case .success(let urls) = result else { return }
      add.attach(urls.map { url in { CapturePhotoSource.data(at: url) } })
    }
    .onAppear { add.appState = appState }
    .onReceive(NotificationCenter.default.publisher(for: .deskVoiceRequested)) { _ in listen() }
    .onReceive(NotificationCenter.default.publisher(for: .voiceCaptureFinishRequested)) { _ in if add.voice == .listening { listen() } }
  }

  private func calm(_ animation: Animation) -> Animation? { SerenityLook.Motion.calm(animation, reduceMotion) }

  private var ground: some View {
    RoundedRectangle(cornerRadius: 12, style: .continuous).fill(isOpen ? DeskLook.raised : DeskLook.panel)
  }

  @ViewBuilder
  private var edge: some View {
    if speaks {
      DeskGlowEdge(recorder: add.recorder)
    } else {
      RoundedRectangle(cornerRadius: 12, style: .continuous)
        .strokeBorder(isDropping ? DeskLook.accent : isOpen || isOver ? DeskLook.ink.opacity(0.155) : DeskLook.hairline, lineWidth: 1)
        .allowsHitTesting(false)
    }
  }

  // MARK: The line

  private var line: some View {
    HStack(alignment: .top, spacing: 12) {
      SerenityIconView(add.isJournal ? .pen : .plus, size: 18)
        .foregroundStyle(isOpen ? DeskLook.ink : DeskLook.dim)
        .frame(height: 22)
      ZStack(alignment: .topLeading) {
        if speaks {
          DeskHeard(live: add.live, heard: add.heard, isSorting: add.voice == .sorting, isJournal: add.isJournal)
        } else {
          DeskField(
            id: .add, text: $add.text, focus: $desk.focus, placeholder: add.isJournal ? "Write about today" : "Add a task",
            style: DeskText.field, lineHeight: 22, marks: add.marks, minLines: 2, maxHeight: 160,
            pastePhotos: { data in add.attach(data.map { item in { item } }) }, key: key
          )
        }
      }
      .frame(maxWidth: .infinity, minHeight: 44, alignment: .topLeading)
      controls.frame(height: 22).frame(maxHeight: .infinity, alignment: .bottom)
    }
    .fixedSize(horizontal: false, vertical: true)
    .padding(EdgeInsets(top: 11, leading: 14, bottom: 11, trailing: 8))
  }

  @ViewBuilder
  private var controls: some View {
    if speaks {
      DeskVoiceControls(recorder: add.recorder, isSorting: add.voice == .sorting, isJournal: add.isJournal, cancel: cancelVoice, stop: listen)
    } else {
      HStack(spacing: 10) {
        if add.isReading { ProgressView().controlSize(.small) }
        if !add.commands.isEmpty {
          EmptyView()
        } else if add.isInUse {
          Button(action: submit) {
            HStack(spacing: 7) {
              Text(add.addTitle)
              Image(systemName: "return").font(.system(size: 10.5, weight: .medium)).opacity(0.55)
            }
          }
          .buttonStyle(DeskQuietStyle(look: .strong, padding: 11))
          .disabled(!add.canAdd)
          .accessibilityLabel(add.addTitle)
        } else {
          if add.hasProvider, !add.isJournal {
            DeskIconButton(icon: .camera, label: "Add from a photo", hint: "Add from a photo, or drop one here") { add.choosesPhotos = true }
          }
          DeskIconButton(icon: .microphone, label: "Speak", hint: "Speak, ⌥Space", action: listen)
        }
      }
    }
  }

  // MARK: What is under it

  @ViewBuilder
  private var more: some View {
    VStack(alignment: .leading, spacing: 0) {
      if !add.photos.isEmpty || add.isLoadingPhotos { photoStrip }
      if add.isCommand || !add.commands.isEmpty { commands } else if add.isMany { list }
      SerenityFlowLayout(spacing: 6) { options }
        .padding(EdgeInsets(top: 1, leading: 44, bottom: 13, trailing: 14))
    }
  }

  @ViewBuilder
  private var options: some View {
    if let note = add.note { Text(verbatim: note).look(DeskText.detail).foregroundStyle(DeskLook.dim).frame(minHeight: 28) }
    if add.isJournalLine {
      DeskChip(id: "add-mood", text: add.chosen.mood.map(DeskWords.mood) ?? "Mood", isQuiet: add.chosen.mood == nil) { DeskMoodMenu(mood: add.chosen.mood) { add.chosen.mood = $0; back() } }
    } else if add.isCommand {
      EmptyView()
    } else if add.isMany {
      Button(add.things.count > 1 ? "Keep as one task" : "Add it as a task instead") { add.keepAsOne(); back() }
        .buttonStyle(DeskQuietStyle(look: .faint, height: 28, padding: 0, text: DeskText.detail))
    } else if !add.photos.isEmpty {
      Text("Say what to do with \(add.photos.count == 1 ? "it" : "them"), or press Return").look(DeskText.detail).foregroundStyle(DeskLook.dim).frame(minHeight: 28)
    } else {
      let draft = add.draft, projects = DeskReading.projects(for: add.text, in: appState.projects)
      DeskTaskChips(prefix: "add", values: .init(draft: draft, isLengthChosen: draft.minutes != nil), fixed: fixed(on: draft.day), suggested: projects) { change in
        switch change {
        case .day(let day): add.chosen.day = day
        case .hour(let hour): add.chosen.hour = .some(hour)
        case .minutes(let minutes): add.chosen.minutes = minutes
        case .project(let id):
          if let project = projects.first(where: { $0.id == id }) { add.finishProject(project) } else { add.chosen.project = .some(id) }
        case .priority(let priority): add.chosen.priority = priority
        case .repeats(let pattern): add.chosen.repeats = .some(pattern)
        case .remindsDaily(let isOn): add.chosen.remindsDaily = isOn
        }
        back()
      }
    }
  }

  private func fixed(on day: Date?) -> [DayShape.Entry] {
    DayShape.make(tasks: appState.tasks, focusBlocks: appState.focusBlocks, now: day ?? Date()).fixed
  }

  private var list: some View {
    VStack(spacing: 0) {
      ForEach(add.things) { thing in DeskThingRow(thing: thing, projects: appState.projects, goals: appState.goals) { add.leaveOut(thing.id) } }
    }
    .padding(EdgeInsets(top: 0, leading: 14, bottom: 7, trailing: 8))
  }

  private var photoStrip: some View {
    HStack(spacing: 14) {
      ForEach(add.photos) { photo in CapturePhotoThumbnail(photo: photo, size: CGSize(width: 96, height: 72)) { add.remove(photo) } }
      if add.isLoadingPhotos { ProgressView().controlSize(.small) }
    }
    .padding(EdgeInsets(top: 6, leading: 44, bottom: 12, trailing: 14))
    .disabled(add.isReading)
  }

  @ViewBuilder
  private var commands: some View {
    VStack(alignment: .leading, spacing: 1) {
      if case .command(let preview) = add.command {
        SerenityFlowLayout(spacing: 6) {
          ForEach(Array(DeskCommandWords.chips(preview).enumerated()), id: \.offset) { _, chip in
            Text(verbatim: chip.text).look(DeskText.detail).foregroundStyle(chip.isWrong ? DeskLook.late : DeskLook.ink)
              .padding(.horizontal, 9).frame(height: 26)
              .background(DeskLook.pressed, in: RoundedRectangle(cornerRadius: 7, style: .continuous))
          }
          Text(verbatim: appState.captureCommandProgress?.message ?? DeskCommandWords.help(preview)).look(DeskText.detail).foregroundStyle(DeskLook.dim).frame(minHeight: 26)
        }
        .padding(EdgeInsets(top: 1, leading: 44, bottom: 6, trailing: 14))
      } else {
        ForEach(Array(add.commands.enumerated()), id: \.element) { i, kind in
          DeskMenuRow(title: kind.token, note: kind.summary) { add.commandAt = i; add.finishCommand(); back() }
            .background(i == add.commandAt ? DeskLook.selected : .clear, in: RoundedRectangle(cornerRadius: 6, style: .continuous))
        }
        .padding(EdgeInsets(top: 0, leading: 35, bottom: 0, trailing: 14))
      }
    }
  }

  // MARK: Doing it

  private func back() {
    desk.menu = nil
    desk.focus = .add
  }

  private func submit() {
    desk.menu = nil
    Task {
      if let row = await add.add(calm: reduceMotion) {
        withAnimation(calm(SerenityLook.Motion.ease(0.42))) { desk.landed = row }
        if case .task(let id) = row, let due = appState.task(id)?.dueDate, Calendar.current.isDateInTomorrow(due) { desk.folds.insert(.tomorrow) }
        desk.reveal = row
      }
      desk.focus = .add
    }
  }

  private func listen() {
    desk.menu = nil
    Task {
      await add.hear()
      if add.voice == .off { desk.focus = .add }
    }
  }

  private func cancelVoice() {
    add.hush()
    desk.focus = .add
  }

  private func key(_ key: DeskFieldKey) -> Bool {
    let commands = add.commands
    if !commands.isEmpty {
      switch key {
      case .up: add.commandAt = (add.commandAt - 1 + commands.count) % commands.count
      case .down: add.commandAt = (add.commandAt + 1) % commands.count
      case .enter, .tab: add.finishCommand()
      case .escape: return false
      }
      return true
    }
    if key == .enter || key == .tab, let project = DeskReading.projects(for: add.text, in: appState.projects).first, !add.isJournalLine {
      add.finishProject(project)
      return true
    }
    switch key {
    case .enter:
      if add.canAdd { submit() }
      return true
    case .down:
      guard !desk.rows.isEmpty else { return false }
      desk.step(1)
      return true
    default: return false
    }
  }
}

extension Notification.Name {
  /// Option-Space while Serenity itself is in front.
  static let deskVoiceRequested = Notification.Name("serenity.desk.voiceRequested")
}

// MARK: - One of several things

private struct DeskThingRow: View {
  let thing: DeskThing
  let projects: [ProjectEntity]
  let goals: [GoalEntity]
  let leaveOut: () -> Void

  var body: some View {
    let words = words
    HStack(spacing: 12) {
      Group {
        if let icon = words.icon { SerenityIconView(icon, size: 17) } else { RoundedRectangle(cornerRadius: 5, style: .continuous).strokeBorder(DeskLook.ink.opacity(0.38), lineWidth: 1.5).frame(width: 16, height: 16) }
      }
      .foregroundStyle(DeskLook.mid)
      .frame(width: 18)
      Text(verbatim: words.title).look(DeskText.body).foregroundStyle(DeskLook.ink).lineLimit(1)
      Spacer(minLength: 0)
      Text(verbatim: words.note).look(DeskText.detail).foregroundStyle(DeskLook.dim).lineLimit(1).fixedSize()
      DeskIconButton(icon: .close, label: "Leave out \(words.title)", size: 28, iconSize: 14, hint: "Leave out", action: leaveOut)
    }
    .frame(minHeight: 40)
    .overlay(alignment: .top) { Rectangle().fill(DeskLook.hairline).frame(height: 1) }
  }

  private var words: (icon: SerenityIcon?, title: String, note: String) {
    switch thing.kind {
    case .task(let draft):
      let day = draft.isUndated ? "No day yet" : draft.day.map { DeskClock.day($0) } ?? "Today"
      let parts = [day, draft.hour.map { "at \(DeskClock.short($0))" }, draft.minutes.map { DeskClock.length(Double($0)) }, projects.first { $0.id == draft.projectID }?.name]
      let daily = draft.remindsDaily == true ? DailyReminder.words(until: draft.day) : nil
      return (nil, draft.title, ([daily ?? day] + parts.dropFirst()).compactMap { $0 }.joined(separator: " "))
    case .other(let item):
      switch item.kind {
      case .goalCheckIn:
        let goal = goals.first { $0.id == item.goalId }
        return (.goals, [GoalReport.format(item.amount ?? 0), goal?.config.unit].compactMap { $0 }.joined(separator: " "), goal?.title ?? "")
      case .routineDone: return (.repeats, item.text, "Log it for today")
      case .taskDone: return (.tick, item.text, "Mark as done")
      default: return (.pen, item.text, "Journal")
      }
    }
  }
}

/// What a /slack or /github line was understood to mean.
enum DeskCommandWords {
  static func chips(_ preview: CaptureCommandPreview) -> [(text: String, isWrong: Bool)] {
    var chips = [(preview.kind.token, false)]
    if preview.exceedsLimit { chips.append(("\(preview.references.count) links", true)) } else { chips += preview.references.map { ($0.label, false) } }
    chips += preview.rejections.map { ($0.reason.chipLabel, true) }
    return chips
  }

  static func help(_ preview: CaptureCommandPreview) -> String {
    if let wrong = preview.settledError { return wrong.errorDescription ?? "Fix the link to go on." }
    let count = preview.references.count, isSlack = preview.kind == .slack
    guard count > 0 else { return isSlack ? "Paste a Slack message link" : "Paste a pull request link" }
    return "Reads \(count) \(isSlack ? "thread" : "pull request")\(count == 1 ? "" : "s") and drafts a task from \(count == 1 ? "it" : "them")"
  }
}
