import SwiftUI

/// The one box for tasks and the journal: what is typed, said or photographed in it, and what that is taken to mean.
@MainActor
final class DeskAddModel: ObservableObject {
  enum Voice { case off, listening, sorting, parting }

  /// What was picked on the small buttons. It wins over what the words say.
  struct Choice: Equatable {
    var day: AppState.DeskDay?
    var hour: Double??
    var minutes: Int?
    var project: String??
    var priority: TaskPriority?
    var repeats: TaskRecurringPattern??
    var remindsDaily: Bool?
    var mood: JournalMood?
  }

  @Published var text = "" { didSet { if text != oldValue, !isFilling { typed() } } }
  @Published var chosen = Choice()
  @Published private(set) var things: [DeskThing] = []
  @Published private(set) var marks: [NSRange] = []
  @Published private(set) var isMany = false
  @Published private(set) var command = CaptureCommandInput.none
  @Published var commandAt = 0
  @Published private(set) var photos: [CapturePhoto] = []
  @Published private(set) var isLoadingPhotos = false
  /// The provider is reading a photo or taking a long line apart.
  @Published private(set) var isReading = false
  @Published private(set) var voice = Voice.off
  @Published private(set) var heard = ""
  @Published private(set) var note: String?
  @Published var choosesPhotos = false

  /// What a new task on this page has when nothing else is said.
  struct About: Equatable {
    var projectID: String?
    var isUndated = false
  }

  weak var appState: AppState?
  var about = About() { didSet { if about != oldValue, !isFound { read() } } }
  var isJournal = false { didSet { if isJournal != oldValue { typed() } } }

  let recorder = VoiceRecorder()
  let live = LiveTranscriber()

  private var isFilling = false
  private var isWhole = false
  private var source: String?
  /// Found by the provider, so typing again throws it away.
  private var isFound = false

  var words: String { text.trimmingCharacters(in: .whitespacesAndNewlines) }
  var isInUse: Bool { !words.isEmpty || !photos.isEmpty || isLoadingPhotos || voice != .off || isReading }
  var isJournalLine: Bool { isJournal || words.lowercased().hasPrefix("journal:") }
  var hasProvider: Bool { appState?.defaultQuickCaptureCredentialID != nil }
  var isCommand: Bool { command != .none }

  /// The commands a slash being spelled could still mean.
  var commands: [CaptureCommandKind] {
    if case .menu(let query) = command { return CaptureCommandKind.matching(query) }
    return []
  }

  /// The single task being typed, with what was picked for it.
  var draft: DeskThing.Draft {
    var draft: DeskThing.Draft
    if let first = things.first, case .task(let read) = first.kind { draft = read } else { draft = DeskThing.Draft(title: "") }
    switch chosen.day {
    case .on(let day):
      draft.day = day
      draft.isUndated = false
    case .some(.none), .some(.someday):
      draft.day = nil
      draft.hour = nil
      draft.isUndated = true
      if chosen.day == .someday { draft.tags.append(AppState.somedayTag) }
    case nil: break
    }
    if let hour = chosen.hour {
      draft.hour = hour
      if hour != nil, chosen.day == nil { draft.isUndated = false }
    }
    if let minutes = chosen.minutes { draft.minutes = minutes }
    if let project = chosen.project { draft.projectID = project }
    if let priority = chosen.priority { draft.priority = priority }
    if let repeats = chosen.repeats { draft.repeats = repeats }
    if let remindsDaily = chosen.remindsDaily { draft.remindsDaily = remindsDaily }
    return draft
  }

  var canAdd: Bool {
    if isReading || isLoadingPhotos || voice != .off { return false }
    if !photos.isEmpty && !isFound { return hasProvider && !isCommand }
    switch command {
    case .menu: return false
    case .command(let preview): return preview.settledError == nil && !preview.references.isEmpty
    case .none: return isMany ? !things.isEmpty : !words.isEmpty
    }
  }

  var addTitle: String {
    if isReading { return photos.isEmpty ? "Sorting" : "Reading" }
    if !photos.isEmpty && !isFound { return "Read" }
    if isCommand { return "Fetch" }
    if isJournalLine { return "Save" }
    if needsSorting { return "Sort" }
    if isMany { return things.count > 1 ? "Add \(things.count)" : things.first?.isTask ?? true ? "Add" : "Log" }
    return "Add"
  }

  private var needsSorting: Bool {
    !isJournalLine && !isWhole && !isFound && hasProvider && (DeskReading.namesDeadline(words) || !isMany && DeskReading.needsHelp(words))
  }

  // MARK: Typing

  private func typed() {
    isFound = false
    source = nil
    note = nil
    if words.isEmpty { isWhole = false }
    read()
  }

  private func fill(_ words: String) {
    isFilling = true
    text = words
    isFilling = false
  }

  private func read() {
    command = isJournal ? .none : CaptureCommandParser.inspect(text)
    commandAt = 0
    guard !words.isEmpty, !isJournalLine, !isCommand else {
      things = []
      marks = []
      isMany = false
      return
    }
    let projects = appState?.projects ?? [], context = appState?.voiceCaptureContext ?? VoiceCaptureContext()
    let whole = DeskReading.read(text, projects: projects)
    let parts = isWhole ? [text] : DeskReading.parts(text)
    marks = whole.marks
    var next: [DeskThing]
    if parts.count > 1 {
      next = parts.map { part in DeskThing.finished(part, context: context).map(DeskThing.init) ?? DeskThing(DeskReading.read(part, projects: projects)) }
      isMany = true
    } else if !isWhole, let item = DeskThing.finished(text, context: context) {
      next = [DeskThing(item)]
      isMany = true
    } else {
      next = [DeskThing(whole)]
      isMany = false
    }
    // The same line keeps its row while it is being typed.
    for i in next.indices where i < things.count && next[i].isTask && things[i].isTask { next[i].id = things[i].id }
    things = next.map(placed)
  }

  private func placed(_ thing: DeskThing) -> DeskThing {
    guard case .task(var draft) = thing.kind else { return thing }
    var thing = thing
    if draft.projectID == nil { draft.projectID = about.projectID }
    if about.isUndated, draft.day == nil, draft.hour == nil, draft.repeats == nil { draft.isUndated = true }
    thing.kind = .task(draft)
    return thing
  }

  func leaveOut(_ id: String) {
    things.removeAll { $0.id == id }
    if things.isEmpty { clear() }
  }

  func keepAsOne() {
    isWhole = true
    isFound = false
    source = nil
    read()
  }

  func finishProject(_ project: ProjectEntity) {
    chosen.project = project.id
    text = text.replacingOccurrences(of: #"\s*#[\w-]*$"#, with: " ", options: .regularExpression)
  }

  func finishCommand() {
    guard commands.indices.contains(commandAt) else { return }
    text = commands[commandAt].token + " "
  }

  func clear() {
    if voice != .off { hush() }
    fill("")
    chosen = Choice()
    photos = []
    isWhole = false
    isFound = false
    source = nil
    note = nil
    read()
  }

  // MARK: Adding

  /// The row the new thing will stand in, once there is one.
  func add(calm: Bool = false) async -> DeskModel.Row? {
    guard canAdd, let appState else { return nil }
    if !photos.isEmpty && !isFound {
      await readPhotos()
      return nil
    }
    if isCommand {
      isReading = true
      let isDone = await appState.submitCapture(text, credentialID: appState.defaultQuickCaptureCredentialID)
      isReading = false
      if isDone { clear() }
      return nil
    }
    if isJournalLine {
      let line = isJournal ? words : words.replacingOccurrences(of: "journal:", with: "", options: [.caseInsensitive, .anchored]).trimmingCharacters(in: .whitespacesAndNewlines)
      guard !line.isEmpty else { return nil }
      let id = UUID().uuidString, tags = DeskAddModel.tags(in: line), mood = chosen.mood
      clear()
      await appState.undoable("Saved in your journal", [.entry(id)]) {
        await appState.deskWrite(line, mood: mood, tags: tags, id: id)
      }
      return .entry(id)
    }
    if needsSorting {
      await sortTyped()
      return nil
    }
    var saved = things
    if !isMany, let first = saved.first {
      saved[0] = first
      saved[0].kind = .task(draft)
    }
    let from = source
    clear()
    await appState.deskAdd(saved, source: from)
    return saved.first(where: \.isTask).map { .task($0.id) }
  }

  static func tags(in line: String) -> [String] {
    let found = line.matches(of: #/(?:^|\s)\#([\p{L}_][\w\-]*)/#).map { String($0.output.1).lowercased() }
    return found.reduce(into: []) { if !$0.contains($1) { $0.append($1) } }
  }

  private func take(_ found: [DeskThing], from source: String?) {
    let items = found.map(placed)
    self.source = source
    marks = []
    if items.count == 1, let only = items.first, case .task(let draft) = only.kind {
      // One task is simply the line, with its day and length on the buttons.
      fill(draft.title)
      things = [only]
      isMany = false
    } else {
      things = items
      isMany = true
    }
    isFound = true
  }

  private func sortTyped() async {
    guard let appState else { return }
    isReading = true
    defer { isReading = false }
    let asked = text
    do {
      let items = try await appState.splitVoiceCapture(transcript: words)
      guard text == asked else { return }
      if items.isEmpty { keepAsOne() } else { take(items.map(DeskThing.init), from: nil) }
    } catch {
      note = "Your AI provider could not sort it. Press Return to add it as \(isMany ? "it stands" : "one task")."
      if isMany { isFound = true } else { isWhole = true }
    }
  }

  // MARK: Photos

  func attach(_ sources: [() async -> Data?]) {
    guard !isReading, !isLoadingPhotos, !isJournal, hasProvider else {
      if !hasProvider { appState?.showToast("Reading photos needs an AI provider") }
      return
    }
    isLoadingPhotos = true
    let room = CapturePhoto.limit - photos.count
    Task {
      var isUnreadable = false
      for source in sources.prefix(room) {
        if let data = await source(), let photo = await CapturePhoto.prepare(data) { photos.append(photo) } else { isUnreadable = true }
      }
      isLoadingPhotos = false
      if isUnreadable {
        appState?.showToast("That file couldn't be opened as a picture")
      } else if sources.count > room {
        appState?.showToast("Up to \(CapturePhoto.limit) photos at once")
      }
    }
  }

  func remove(_ photo: CapturePhoto) { photos.removeAll { $0 == photo } }

  private func readPhotos() async {
    guard let appState, let credential = appState.defaultQuickCaptureCredentialID else { return }
    isReading = true
    defer { isReading = false }
    do {
      let items = try await appState.readPhotoTasks(photos, instruction: words, credentialID: credential)
      if items.isEmpty { note = PhotoCaptureParser.nothingFound(photoCount: photos.count) } else { take(items.map(DeskThing.init), from: "photo") }
    } catch {
      note = "Could not read the photo. \(error.localizedDescription)"
    }
    await appState.refreshAIWorkflows()
  }

  // MARK: Speaking

  func hear() async {
    switch voice {
    case .listening: await stop()
    case .sorting, .parting: return
    case .off:
      guard await VoiceRecorder.requestPermission() else {
        appState?.showError(title: "No microphone", message: "Allow Serenity in System Settings, Privacy & Security, Microphone.")
        return
      }
      do {
        clear()
        try recorder.start()
        heard = ""
        voice = .listening
        live.start()
      } catch {
        appState?.showError(title: "Recording could not start", message: error.localizedDescription)
      }
    }
  }

  private func stop() async {
    guard let appState, let url = recorder.stop() else { return hush() }
    heard = live.text
    live.stop()
    voice = .sorting
    do {
      let result = try await appState.transcribeVoiceCapture(fileURL: url)
      guard voice == .sorting else { return }
      heard = result.text
      if case .apple(let onDevice) = result.engine {
        note = [onDevice ? "Written down on this device" : "Written down by Apple", result.fallbackReason].compactMap { $0 }.joined(separator: ", ")
      }
      let kept = note
      if isJournal {
        fill(result.text)
      } else {
        let items = await sorted(result.text)
        guard voice == .sorting else { return }
        fill(result.text)
        take(items, from: "voice")
      }
      note = kept
      voice = .parting
      try? await Task.sleep(for: .milliseconds(680))
      if voice == .parting { voice = .off }
    } catch {
      voice = .off
      note = error.localizedDescription
    }
  }

  private func sorted(_ said: String) async -> [DeskThing] {
    guard let appState else { return [] }
    if hasProvider, let items = try? await appState.splitVoiceCapture(transcript: said), !items.isEmpty { return items.map(DeskThing.init) }
    let context = appState.voiceCaptureContext
    return DeskReading.parts(said).map { part in DeskThing.finished(part, context: context).map(DeskThing.init) ?? DeskThing(DeskReading.read(part, projects: appState.projects)) }
  }

  func hush() {
    recorder.cancel()
    live.stop()
    heard = ""
    voice = .off
  }

#if DEBUG
  /// For pictures and tests, which must not record anybody.
  func pretend(_ voice: Voice, heard: String) {
    self.voice = voice
    self.heard = heard
  }
#endif
}
