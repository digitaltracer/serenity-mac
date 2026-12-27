#if os(iOS)
import Speech
import SwiftUI

/// Four weeks of writing as a hill, as high as you wrote each day, and the entries under it.
struct PhoneJournalView: View {
  @EnvironmentObject private var appState: AppState
  @EnvironmentObject private var sheets: PhoneSheets
  @EnvironmentObject private var land: PhoneLand
  @Environment(\.phoneTabIsShown) private var isShown
  @StateObject private var list = PhoneListModel()
  @State private var touched: Int?
  @State private var tag: String?

  var body: some View {
    TimelineView(.everyMinute) { _ in page(Date()) }
      .onChange(of: isShown) { _, shown in if !shown { (touched, tag) = (nil, nil) } }
  }

  private func page(_ now: Date) -> some View {
    let month = MonthShape.words(appState.journalEntries, now: now), last = MonthShape.u(day: MonthShape.count - 1)
    let written = appState.journalEntries.filter { Calendar.current.isDate($0.date, equalTo: now, toGranularity: .month) }
    let days = Set(written.map { Calendar.current.startOfDay(for: $0.date) }).count, day = touched.map { month.days[$0] }
    return PhoneLandPage(
      now: now,
      line: day.map { line($0, now: now) } ?? "written in \(now.formatted(.dateTime.month(.wide))), \(written.isEmpty ? "no" : "\(written.count)") entr\(written.count == 1 ? "y" : "ies")",
      labels: month.labels(now: now),
      pose: .place(touched.map(MonthShape.u(day:)) ?? last, warm: MonthShape.u(day: 20)...1),
      hill: month.wordsHill,
      hillKey: month.days.map(\.amount),
      list: list,
      touch: { place in touch(place.map(MonthShape.day(at:))) }
    ) {
      if let day {
        LandscapeFigure([.init(number: "\(day.amount)", unit: day.amount == 1 ? "word" : "words")])
      } else {
        PhoneCounted(value: Double(days)) { LandscapeFigure([.init(number: "\(Int($0.rounded()))", unit: days == 1 ? "day" : "days")]) }
      }
    } content: { _ in
      VStack(alignment: .leading, spacing: 0) {
        Button { sheets.open(.write(JournalDraft())) } label: {
          Text("Write about today")
            .look(PhoneText.body)
            .foregroundStyle(PhoneLook.dim)
            .padding(.horizontal, 20)
            .frame(maxWidth: .infinity, minHeight: 56, alignment: .leading)
            .contentShape(Capsule())
            .background { PhonePillGround() }
        }
        .buttonStyle(.plain)
        .padding(EdgeInsets(top: 14, leading: 4, bottom: 14, trailing: 4))
        if !tags.isEmpty {
          PhoneChoices(choices: [("All", nil)] + tags.map { ($0, Optional($0)) }, selected: .some(tag), edge: 16) { tag = $0 }
            .padding(.bottom, 6)
        }
        entries(now)
      }
    }
  }

  private func line(_ day: MonthShape.Day, now: Date) -> String {
    let mood = appState.journalEntries.last { Calendar.current.isDate($0.date, inSameDayAs: day.date) && $0.mood != nil }?.mood
    return PhoneClock.day(day.date, now: now) + (mood.map { ", \(JournalPreview.title(for: $0).lowercased())" } ?? "")
  }

  private func touch(_ day: Int?) {
    guard day != touched else { return }
    if day != nil { PhoneHaptics.selection() }
    touched = day
    land.stage.light(day.map { (MonthShape.u(day: $0) - 0.016)...(MonthShape.u(day: $0) + 0.016) })
  }

  /// The six you use most.
  private var tags: [String] {
    let counts = appState.journalEntries.flatMap(\.tags).reduce(into: [String: Int]()) { $0[$1, default: 0] += 1 }
    return counts.sorted { ($1.value, $0.key) < ($0.value, $1.key) }.prefix(6).map(\.key)
  }

  private func entries(_ now: Date) -> some View {
    let all = appState.journalEntries.filter { tag == nil || $0.tags.contains(tag ?? "") }.sorted { $0.date > $1.date }
    // Pinned ones lead, except under a tag, where you are looking for something else.
    let shown = tag == nil ? all.filter(\.pinned) + all.filter { !$0.pinned } : all
    return LazyVStack(alignment: .leading, spacing: 0) {
      ForEach(shown) { entry in
        PhoneJournalRow(entry: entry, now: now, isLast: entry.id == shown.last?.id) { sheets.open(.write(JournalDraft(entry))) }
          .contextMenu {
            Button(entry.pinned ? "Unpin" : "Pin") { Task { await appState.phonePin(entry) } }
            Button("Delete", role: .destructive) { Task { await appState.phoneDelete(entry) } }
          }
      }
      if shown.isEmpty { PhoneNothing("Nothing written yet.\nOne line is enough.") }
    }
  }
}

struct PhoneJournalRow: View {
  let entry: JournalEntryEntity
  let now: Date
  var isLast = false
  let open: () -> Void

  var body: some View {
    Button(action: open) {
      VStack(alignment: .leading, spacing: 3) {
        HStack(spacing: 12) {
          Text((entry.pinned ? "Pinned, " : "") + "\(PhoneClock.day(entry.date, now: now)), \(entry.date.formatted(date: .omitted, time: .shortened))")
          if let mood = entry.mood { Text(JournalPreview.title(for: mood)) }
        }
        .look(PhoneText.detail)
        .foregroundStyle(PhoneLook.dim)
        if let title = entry.ownTitle { Text(title).look(PhoneText.row).foregroundStyle(PhoneLook.ink).padding(.top, 1) }
        Text((try? AttributedString(markdown: entry.content, options: .init(interpretedSyntax: .inlineOnlyPreservingWhitespace))) ?? AttributedString(entry.content))
          .look(PhoneText.body)
          .foregroundStyle(PhoneLook.ink)
          .lineSpacing(3)
          .lineLimit(10)
      }
      .multilineTextAlignment(.leading)
      .fixedSize(horizontal: false, vertical: true)
      .padding(EdgeInsets(top: 15, leading: 8, bottom: 16, trailing: 8))
      .frame(maxWidth: .infinity, alignment: .leading)
      .overlay(alignment: .bottom) { if !isLast { PhoneLook.hairline.frame(height: 1) } }
      .contentShape(Rectangle())
    }
    .buttonStyle(.plain)
    .accessibilityElement(children: .combine)
    .accessibilityAddTraits(.isButton)
    .accessibilityHint("Opens it")
  }
}

extension JournalEntryEntity {
  /// Its title, unless that is only the date an untitled entry was given.
  @MainActor var ownTitle: String? {
    guard let title = title?.trimmingCharacters(in: .whitespacesAndNewlines), !title.isEmpty, title != AppState.datedJournalTitle(date), title != AppState.datedJournalTitle(createdAt) else { return nil }
    return title
  }
}

// MARK: - The page you write on

struct JournalDraft: Equatable {
  var id: String?
  var title = ""
  var text = ""
  var mood: JournalMood?
  var tags = ""
  var linksFocus = true
  /// The session it is about, when it was opened from there.
  var focusID: String?
  /// Opened by the microphone, so it listens at once.
  var listens = false

  init(listens: Bool = false) { self.listens = listens }

  @MainActor init(_ entry: JournalEntryEntity) {
    id = entry.id
    title = entry.ownTitle ?? ""
    text = entry.content
    mood = entry.mood
    tags = entry.tags.joined(separator: ", ")
  }

  var words: String { text.trimmingCharacters(in: .whitespacesAndNewlines) }
  var tagList: [String] { tags.split(separator: ",").map { $0.trimmingCharacters(in: CharacterSet(charactersIn: "# ").union(.whitespacesAndNewlines)) }.filter { !$0.isEmpty } }
}

struct PhoneWriteSheet: View {
  @EnvironmentObject private var appState: AppState
  @EnvironmentObject private var sheets: PhoneSheets
  private let was: JournalDraft
  @State private var draft: JournalDraft
  @StateObject private var recorder = VoiceRecorder()
  @StateObject private var live = LiveTranscriber()
  /// What stood on the page before the words being said.
  @State private var before: String?
  @State private var isWritingDown = false
  @State private var isTitling = false
  @State private var problem: String?
  @State private var misses: CGFloat = 0
  @FocusState private var isWriting: Bool

  init(draft: JournalDraft) {
    was = draft
    _draft = State(initialValue: draft)
  }

  private var entry: JournalEntryEntity? { draft.id.flatMap { id in appState.journalEntries.first { $0.id == id } } }
  private var listens: Bool { before != nil && !isWritingDown }

  /// The last session finished today that no entry points at yet.
  private var focus: FocusBlockEntity? {
    guard draft.id == nil else { return nil }
    if let id = draft.focusID { return appState.focusBlocks.first { $0.id == id } }
    return appState.focusBlocks(on: Date()).filter { $0.status == .done && $0.journalEntryId == nil }.max { ($0.finishedAt ?? $0.end) < ($1.finishedAt ?? $1.end) }
  }

  var body: some View {
    PhoneSheetFrame {
      VStack(alignment: .leading, spacing: 0) {
        HStack(spacing: 0) {
          Text(stamp).look(PhoneText.note).foregroundStyle(PhoneLook.dim).accessibilityAddTraits(.isHeader)
          Spacer()
          if let entry {
            top(entry.pinned ? "Unpin" : "Pin") { Task { await appState.phonePin(entry) } }
            top("Delete") { Task { await appState.phoneDelete(entry) } }
          }
        }
        .frame(minHeight: 28)
        HStack(spacing: 8) {
          PhoneField(prompt: "Title, if it wants one", text: $draft.title, style: PhoneText.sheetName).frame(minHeight: 52)
          if draft.title.isEmpty, !draft.words.isEmpty, appState.defaultQuickCaptureCredentialID != nil {
            Button(isTitling ? "Thinking" : "Title it for me", action: titleIt).buttonStyle(PhoneGoStyle(quiet: true)).disabled(isTitling)
          }
        }
        PhoneField(prompt: listens ? "Listening" : misses > 0 ? "Nothing to save yet" : "Write about today", text: $draft.text, style: SerenityLook.TextStyle(size: 19, scalesWith: .title3), lines: 6...400)
          .lineSpacing(4)
          .focused($isWriting)
          .disabled(before != nil)
          .modifier(PhoneShake(times: misses))
          .padding(.vertical, 6)
        if let problem { Text(problem).look(PhoneText.note).foregroundStyle(PhoneLook.late).padding(.vertical, 6) }
        PhoneChoices(choices: JournalPreview.moods.map { (JournalPreview.title(for: $0), $0) }, selected: draft.mood) { draft.mood = draft.mood == $0 ? nil : $0 }
          .padding(.top, 8)
        PhoneField(prompt: "Tags", text: $draft.tags).textInputAutocapitalization(.never).frame(minHeight: 46).padding(.top, 6)
        if let focus {
          Toggle(isOn: $draft.linksFocus) {
            Text("From \(PhoneClock.length(focus.loggedMinutes)) of focus on \(focus.title)").look(PhoneText.note).foregroundStyle(PhoneLook.ink.opacity(0.76))
          }
          .tint(PhoneLook.sun)
          .frame(minHeight: 46)
        }
      }
    } foot: {
      Button(action: dictate) {
        SerenityIconView(.microphone)
          .foregroundStyle(listens ? .white : PhoneLook.ink)
          .frame(width: 52, height: 52)
          .background(listens ? PhoneLook.sun : PhoneLook.ink.opacity(0.08), in: Circle())
          .background { if listens { PhoneListening(level: recorder.levels.last ?? 0) } }
          .contentShape(Circle())
      }
      .buttonStyle(.plain)
      .disabled(isWritingDown)
      .accessibilityLabel(listens ? "Stop dictating" : "Dictate")
      Button(isWritingDown ? "Writing it down" : draft.id == nil ? "Save" : "Done", action: save).buttonStyle(PhoneSaveStyle()).disabled(isWritingDown)
    }
    .onAppear {
      remember()
      if was.listens { dictate() } else if draft.id == nil { isWriting = true }
    }
    .onChange(of: draft) { remember() }
    .onChange(of: live.text) { _, said in if let before, !said.isEmpty { draft.text = Self.joined(before, said) } }
    .onDisappear {
      guard before != nil, !isWritingDown else { return }
      live.stop()
      recorder.cancel()
    }
  }

  private var stamp: String {
    let date = entry?.date ?? Date()
    return "\(PhoneClock.day(date)), \(date.formatted(date: .omitted, time: .shortened))"
  }

  private func top(_ title: String, _ run: @escaping () -> Void) -> some View {
    Button(title) {
      sheets.leave(appState)
      run()
    }
    .buttonStyle(.plain)
    .look(PhoneText.note)
    .foregroundStyle(PhoneLook.dim)
    .padding(.leading, 18)
    .frame(minHeight: 44)
    .contentShape(Rectangle())
    .padding(.vertical, -8)
  }

  private func remember() {
    var (was, draft) = (was, draft)
    (was.listens, draft.listens) = (false, false)
    sheets.unsaved = { draft == was || (draft.id == nil && draft.words.isEmpty) ? nil : .write(draft) }
  }

  private func titleIt() {
    isTitling = true
    let text = draft.words, date = entry?.date ?? Date()
    Task {
      let title = await appState.journalTitle("", content: text, date: date)
      isTitling = false
      if draft.title.isEmpty, title != AppState.datedJournalTitle(date) { draft.title = title }
    }
  }

  // MARK: Saying it

  static func joined(_ before: String, _ said: String) -> String {
    before + (before.isEmpty || before.last?.isWhitespace == true ? "" : " ") + said
  }

  private func dictate() {
    if before != nil { return stop() }
    problem = nil
    isWriting = false
    Task {
      guard await VoiceRecorder.requestPermission() else { return problem = "Allow the microphone in Settings › Serenity to dictate." }
      if SFSpeechRecognizer.authorizationStatus() == .notDetermined { _ = await AppleSpeechTranscriber.requestPermission() }
      do {
        try recorder.start()
        before = draft.text
        live.start()
        PhoneHaptics.holdStart()
      } catch {
        problem = "Recording could not start: \(error.localizedDescription)"
      }
    }
  }

  /// The live words are a first go. The recording is what counts, as everywhere in the app.
  private func stop() {
    live.stop()
    guard let start = before, let url = recorder.stop() else { return before = nil }
    isWritingDown = true
    Task {
      defer {
        try? FileManager.default.removeItem(at: url)
        isWritingDown = false
        before = nil
      }
      do {
        let said = try await appState.transcribeVoiceCapture(fileURL: url).text
        if !said.isEmpty { draft.text = Self.joined(start, said) }
      } catch {
        if draft.text == start { problem = error.localizedDescription }
      }
    }
  }

  private func save() {
    if before != nil {
      live.stop()
      recorder.cancel()
      before = nil
    }
    guard !draft.words.isEmpty else {
      PhoneHaptics.warning()
      return withAnimation(.linear(duration: 0.4)) { misses += 1 }
    }
    let draft = draft, block = draft.linksFocus ? focus : nil, isSame = draft == was
    sheets.close()
    guard !isSame else { return }
    Task { await appState.phoneWrite(draft, focus: block) }
  }
}

/// A soft ring around the microphone, as wide as you are loud.
private struct PhoneListening: View {
  let level: CGFloat
  @Environment(\.accessibilityReduceMotion) private var reduceMotion

  var body: some View {
    Circle().fill(PhoneLook.sun.opacity(0.24)).scaleEffect(1.08 + (reduceMotion ? 0 : min(level, 1) * 0.32)).animation(.easeOut(duration: 0.12), value: level)
  }
}

extension AppState {
  /// Saves exactly what was written. An entry without a title stays without one.
  func phoneWrite(_ draft: JournalDraft, focus: FocusBlockEntity? = nil) async {
    let id = draft.id ?? UUID().uuidString, now = Date(), title = draft.title.trimmingCharacters(in: .whitespacesAndNewlines).nilIfEmpty
    let isNew = draft.id == nil
    await undoable(isNew ? "Saved in your journal" : "Changed", [.entry(id)]) {
      do {
        if var entry = journalEntries.first(where: { $0.id == id }) {
          // The date it was given for want of a title is not taken for one.
          entry.title = title ?? (entry.ownTitle == nil ? entry.title : nil)
          entry.content = draft.words
          entry.mood = draft.mood
          entry.tags = draft.tagList
          entry.updatedAt = now
          try await saveJournalEntry(entry)
        } else {
          try await createJournalEntry(JournalEntryEntity(id: id, title: title, content: draft.words, date: now, tags: draft.tagList, createdAt: now, updatedAt: now, pinned: false, mood: draft.mood, attachments: [], userId: nil))
          if let focus { await linkFocusBlock(id: focus.id, toJournalEntry: id) }
        }
        PhoneHaptics.success()
        await refreshCoreWorkflowData()
      } catch {
        showError(title: "Your entry could not be saved", message: error.localizedDescription)
      }
    }
  }

  func phonePin(_ entry: JournalEntryEntity) async {
    await undoable(entry.pinned ? "Not pinned any more" : "Pinned to the top", [.entry(entry.id)]) { await toggleJournalPin(id: entry.id) }
  }

  func phoneDelete(_ entry: JournalEntryEntity) async {
    await undoable("Deleted from your journal", [.entry(entry.id)]) { await deleteJournalEntry(id: entry.id) }
  }
}
#endif
