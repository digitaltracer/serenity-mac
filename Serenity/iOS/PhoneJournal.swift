#if os(iOS)
import SwiftUI

private struct PhoneJournalTarget: Identifiable {
  let entry: JournalEntryEntity?
  var id: String { entry?.id ?? "new" }
}

/// Entries by day, newest first, with search and a composer.
struct PhoneJournalView: View {
  @EnvironmentObject private var appState: AppState
  @State private var query = ""
  @State private var target: PhoneJournalTarget?

  var body: some View {
    let entries = filtered
    let days = Dictionary(grouping: entries) { Calendar.current.startOfDay(for: $0.date) }
    let thisMonth = appState.journalEntries.filter { Calendar.current.isDate($0.date, equalTo: Date(), toGranularity: .month) }.count

    ScrollView {
      VStack(alignment: .leading, spacing: 14) {
        HStack(alignment: .bottom) {
          VStack(alignment: .leading, spacing: 2) {
            Text("Journal")
              .font(.system(size: 34, weight: .bold))
              .accessibilityAddTraits(.isHeader)
            Text(thisMonth == 1 ? "1 entry this month" : "\(thisMonth) entries this month")
              .font(SerenityType.body)
              .foregroundStyle(SerenityPalette.textSecondary)
          }
          Spacer()
          Button {
            target = PhoneJournalTarget(entry: nil)
          } label: {
            Image(systemName: "square.and.pencil")
              .font(.system(size: 17, weight: .semibold))
              .foregroundStyle(SerenityPalette.primaryActionForeground)
              .frame(width: 44, height: 44)
              .background(SerenityPalette.primaryActionBackground, in: Circle())
          }
          .buttonStyle(.plain)
          .accessibilityLabel("New entry")
        }

        HStack(spacing: 8) {
          Image(systemName: "magnifyingglass")
            .foregroundStyle(SerenityPalette.textSecondary)
          TextField("Search entries", text: $query)
            .submitLabel(.search)
        }
        .padding(.horizontal, 12)
        .frame(minHeight: 44)
        .background(SerenityPalette.inputBackground, in: RoundedRectangle(cornerRadius: 12, style: .continuous))

        if entries.isEmpty {
          Text(query.isEmpty ? "Nothing written yet. Tap the pencil, or say a journal line into capture." : "No entries match.")
            .font(SerenityType.body)
            .foregroundStyle(SerenityPalette.textSecondary)
        }

        ForEach(days.keys.sorted(by: >), id: \.self) { day in
          Text(day.formatted(.dateTime.weekday(.wide).day().month(.wide)).uppercased())
            .font(.system(size: 11, weight: .semibold))
            .tracking(0.9)
            .foregroundStyle(SerenityPalette.textSecondary)
            .padding(.top, 4)
          PhoneCard(padding: EdgeInsets(top: 0, leading: 16, bottom: 0, trailing: 16)) {
            let dayEntries = (days[day] ?? []).sorted { $0.date > $1.date }
            ForEach(Array(dayEntries.enumerated()), id: \.element.id) { index, entry in
              if index > 0 { PhoneRowDivider() }
              row(entry)
            }
          }
        }
      }
      .padding(.horizontal, 16)
      .padding(.vertical, 8)
    }
    .scrollDismissesKeyboard(.interactively)
    .refreshable { await appState.refreshCoreWorkflowData() }
    .onAppear {
      consumeComposeRequest()
      Task { await appState.refreshCoreWorkflowData() }
    }
    .onChange(of: appState.journalComposeRequested) { _, _ in consumeComposeRequest() }
    .sheet(item: $target) { target in
      PhoneJournalComposer(entry: target.entry)
        .environmentObject(appState)
    }
  }

  private func consumeComposeRequest() {
    guard appState.journalComposeRequested else { return }
    appState.journalComposeRequested = false
    target = PhoneJournalTarget(entry: nil)
  }

  private var filtered: [JournalEntryEntity] {
    let needle = query.trimmingCharacters(in: .whitespacesAndNewlines)
    guard !needle.isEmpty else { return appState.journalEntries }
    return appState.journalEntries.filter { entry in
      (entry.title ?? "").localizedCaseInsensitiveContains(needle)
        || entry.content.localizedCaseInsensitiveContains(needle)
        || entry.tags.contains { $0.localizedCaseInsensitiveContains(needle) }
    }
  }

  private func row(_ entry: JournalEntryEntity) -> some View {
    Button {
      target = PhoneJournalTarget(entry: entry)
    } label: {
      VStack(alignment: .leading, spacing: 4) {
        HStack(spacing: 6) {
          if entry.pinned {
            Image(systemName: "pin.fill")
              .font(.system(size: 11))
              .foregroundStyle(SerenityPalette.accent)
              .accessibilityLabel("Pinned")
          }
          Text(entry.title ?? "Untitled")
            .font(.system(size: 15, weight: .semibold))
            .foregroundStyle(SerenityPalette.textPrimary)
            .lineLimit(1)
        }
        Text(JournalPreview.inline(entry.content))
          .font(.system(size: 14))
          .foregroundStyle(SerenityPalette.textSecondary)
          .lineLimit(2)
          .multilineTextAlignment(.leading)
        Text(meta(entry))
          .font(.system(size: 12))
          .foregroundStyle(SerenityPalette.textSecondary)
      }
      .frame(maxWidth: .infinity, alignment: .leading)
      .padding(.vertical, 12)
      .contentShape(Rectangle())
    }
    .buttonStyle(.plain)
    .contextMenu {
      Button(entry.pinned ? "Unpin" : "Pin") { Task { await appState.toggleJournalPin(id: entry.id) } }
      Button("Delete", role: .destructive) { Task { await appState.deleteJournalEntry(id: entry.id) } }
    }
  }

  private func meta(_ entry: JournalEntryEntity) -> String {
    var parts = [entry.date.formatted(date: .omitted, time: .shortened)]
    if let mood = entry.mood { parts.append(PhoneJournalComposer.moodTitle(mood)) }
    parts += entry.tags.prefix(3).map { "#\($0)" }
    return parts.joined(separator: " · ")
  }
}

/// Typed or dictated. A blank title is written by Serenity on save, and the toast says what it chose.
struct PhoneJournalComposer: View {
  @EnvironmentObject private var appState: AppState
  @Environment(\.dismiss) private var dismiss
  let entry: JournalEntryEntity?

  @State private var title: String
  @State private var content: String
  @State private var mood: JournalMood?
  @State private var tagsText: String
  @State private var titleWritten = false
  @State private var titling = false
  @State private var saving = false
  @State private var linkFocus = true
  @State private var showTags: Bool
  @StateObject private var recorder = VoiceRecorder()
  @State private var dictating = false
  @State private var transcribing = false
  @FocusState private var bodyFocused: Bool

  static let moods: [JournalMood] = [.happy, .excited, .neutral, .stressed, .sad]

  static func moodTitle(_ mood: JournalMood) -> String {
    switch mood {
    case .happy: return "Good"
    case .excited: return "Energised"
    case .neutral: return "Neutral"
    case .stressed: return "Stressed"
    case .sad: return "Low"
    }
  }

  init(entry: JournalEntryEntity?) {
    self.entry = entry
    _title = State(initialValue: entry?.title ?? "")
    _content = State(initialValue: entry?.content ?? "")
    _mood = State(initialValue: entry?.mood)
    _tagsText = State(initialValue: entry?.tags.joined(separator: ", ") ?? "")
    _showTags = State(initialValue: !(entry?.tags.isEmpty ?? true))
  }

  /// The last session finished today that no entry points at yet.
  private var focusToLink: FocusBlockEntity? {
    guard entry == nil else { return nil }
    return appState.focusBlocks(on: Date())
      .filter { $0.status == .done && $0.journalEntryId == nil }
      .max { ($0.finishedAt ?? $0.end) < ($1.finishedAt ?? $1.end) }
  }

  private var trimmedContent: String {
    content.trimmingCharacters(in: .whitespacesAndNewlines)
  }

  var body: some View {
    NavigationStack {
      ScrollView {
        VStack(alignment: .leading, spacing: 16) {
          Text((entry?.date ?? Date()).formatted(.dateTime.weekday(.wide).day().month(.wide).hour().minute()))
            .font(.system(size: 13))
            .foregroundStyle(SerenityPalette.textSecondary)

          VStack(alignment: .leading, spacing: 4) {
            TextField("Title", text: $title)
              .font(.system(size: 22, weight: .semibold))
              .onChange(of: title) { _, _ in titleWritten = false }
            Text(titleHint)
              .font(.system(size: 13))
              .foregroundStyle(SerenityPalette.textSecondary)
          }

          ZStack(alignment: .topLeading) {
            if content.isEmpty {
              Text("What's on your mind?")
                .font(SerenityType.bodyLarge)
                .foregroundStyle(SerenityPalette.textSecondary)
                .padding(.top, 8)
                .padding(.leading, 5)
                .allowsHitTesting(false)
            }
            TextEditor(text: $content)
              .font(SerenityType.bodyLarge)
              .scrollContentBackground(.hidden)
              .focused($bodyFocused)
              .frame(minHeight: 200)
          }

          if let block = focusToLink {
            Toggle(isOn: $linkFocus) {
              Label("From \(TodayBriefing.durationText(minutes: block.loggedMinutes)) of focus on \(block.title)", systemImage: "timer")
                .font(SerenityType.body)
            }
            .serenitySwitch()
          }

          VStack(alignment: .leading, spacing: 8) {
            Text("How are you feeling?")
              .font(.system(size: 13, weight: .medium))
              .foregroundStyle(SerenityPalette.textSecondary)
            SerenityFlowLayout(spacing: 8) {
              ForEach(Self.moods, id: \.self) { option in
                let selected = mood == option
                Button(Self.moodTitle(option)) {
                  PhoneHaptics.selection()
                  mood = selected ? nil : option
                }
                .font(.system(size: 14, weight: .medium))
                .padding(.horizontal, 14)
                .frame(minHeight: 40)
                .background(selected ? SerenityPalette.accent.opacity(0.18) : SerenityPalette.panelBackgroundRaised, in: Capsule())
                .overlay(Capsule().stroke(selected ? SerenityPalette.accent : SerenityPalette.border, lineWidth: 1))
                .buttonStyle(.plain)
                .accessibilityAddTraits(selected ? [.isSelected] : [])
              }
            }
          }

          if showTags {
            TextField("Tags, separated by commas", text: $tagsText)
              .textInputAutocapitalization(.never)
              .padding(12)
              .background(SerenityPalette.inputBackground, in: RoundedRectangle(cornerRadius: 12, style: .continuous))
          }
        }
        .padding(20)
      }
      .scrollDismissesKeyboard(.interactively)
      .safeAreaInset(edge: .bottom) { toolbarRow }
      .navigationTitle(entry == nil ? "New entry" : "Edit entry")
      .navigationBarTitleDisplayMode(.inline)
      .toolbar {
        ToolbarItem(placement: .cancellationAction) {
          Button("Cancel") {
            if recorder.isRecording { recorder.cancel() }
            dismiss()
          }
        }
        ToolbarItem(placement: .confirmationAction) {
          Button(saving ? "Saving…" : "Save") { save() }
            .disabled(saving || trimmedContent.isEmpty)
        }
      }
      .onAppear { if entry == nil { bodyFocused = true } }
    }
    .interactiveDismissDisabled(!trimmedContent.isEmpty && trimmedContent != entry?.content)
  }

  private var titleHint: String {
    if titling { return "Writing a title…" }
    if titleWritten { return "Written by Serenity. Change it if you like." }
    if title.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
      return "Leave it blank and one is written for you when you save."
    }
    return " "
  }

  private var toolbarRow: some View {
    HStack(spacing: 10) {
      Button {
        toggleDictation()
      } label: {
        Label(dictating ? "Stop" : (transcribing ? "Writing…" : "Dictate"), systemImage: dictating ? "stop.fill" : "mic")
      }
      .buttonStyle(SerenitySecondaryButtonStyle())
      .disabled(transcribing)
      .accessibilityLabel(dictating ? "Stop dictating" : "Dictate into this entry")

      Button("Title it for me") { writeTitle() }
        .buttonStyle(SerenitySecondaryButtonStyle())
        .disabled(trimmedContent.isEmpty || titling)

      Spacer()

      Button {
        showTags.toggle()
      } label: {
        Text("#")
          .font(.system(size: 17, weight: .semibold))
          .frame(width: 44, height: 44)
      }
      .buttonStyle(SerenitySecondaryButtonStyle())
      .accessibilityLabel("Add a tag")
    }
    .padding(.horizontal, 16)
    .padding(.vertical, 8)
    .background(.bar)
  }

  private var tags: [String] {
    tagsText
      .split(separator: ",")
      .map { $0.trimmingCharacters(in: .whitespacesAndNewlines).trimmingCharacters(in: CharacterSet(charactersIn: "#")) }
      .filter { !$0.isEmpty }
  }

  private func writeTitle() {
    titling = true
    let text = trimmedContent
    Task {
      let written = await appState.journalTitle("", content: text, date: entry?.date ?? Date())
      title = written
      titling = false
      titleWritten = true
    }
  }

  private func toggleDictation() {
    if dictating {
      dictating = false
      guard let url = recorder.stop() else { return }
      transcribing = true
      Task {
        defer {
          transcribing = false
          try? FileManager.default.removeItem(at: url)
        }
        do {
          let result = try await appState.transcribeVoiceCapture(fileURL: url)
          content = content.isEmpty ? result.text : content + (content.hasSuffix("\n") ? "" : " ") + result.text
        } catch {
          appState.showToast(error.localizedDescription)
        }
      }
      return
    }
    Task {
      guard await VoiceRecorder.requestPermission() else {
        appState.showToast("Allow the microphone in Settings › Serenity to dictate")
        return
      }
      do {
        try recorder.start()
        PhoneHaptics.holdStart()
        dictating = true
      } catch {
        appState.showToast("Recording could not start: \(error.localizedDescription)")
      }
    }
  }

  private func save() {
    saving = true
    let text = trimmedContent
    let typedTitle = title.trimmingCharacters(in: .whitespacesAndNewlines)
    let chosenMood = mood
    let chosenTags = tags
    let block = linkFocus ? focusToLink : nil
    Task {
      defer { saving = false }
      let resolved = await appState.journalTitle(typedTitle, content: text, date: entry?.date ?? Date())
      if let entry {
        await appState.updateJournalEntry(id: entry.id, title: resolved, content: text, mood: chosenMood, tags: chosenTags)
      } else {
        let id = UUID().uuidString
        guard await appState.createJournalEntry(title: resolved, content: text, mood: chosenMood, tags: chosenTags, id: id) else { return }
        if let block {
          await appState.linkFocusBlock(id: block.id, toJournalEntry: id)
        }
      }
      PhoneHaptics.success()
      appState.showToast(typedTitle.isEmpty ? "Saved and titled “\(resolved)”" : "Entry saved")
      dismiss()
    }
  }
}
#endif
