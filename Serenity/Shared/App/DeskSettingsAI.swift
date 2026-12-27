import SwiftUI

/// Keys, voice, and what the review may read.
struct DeskAISettings: View {
  @EnvironmentObject private var appState: AppState
  @Environment(\.accessibilityReduceMotion) private var reduceMotion
  @AppStorage(VoiceTranscriptionSettings.modelKey) private var voiceModel = VoiceTranscriptionModel.gpt4oTranscribe.rawValue
  @AppStorage(VoiceTranscriptionSettings.vocabularyKey) private var vocabulary = ""
  @AppStorage(VoiceTranscriptionSettings.sourceKey) private var voiceSource = ""
  @State private var form: KeyForm?
  @State private var removing: AICredentialEntity?
  @State private var isTesting = false
#if os(macOS)
  private let device = "this Mac"
#else
  private let device = "this iPad"
#endif

  private func show(_ next: KeyForm?) { withAnimation(SerenityLook.Motion.calm(SerenityLook.Motion.ease(0.3), reduceMotion)) { form = next } }

  var body: some View {
    VStack(alignment: .leading, spacing: 0) {
      DeskHeading("Providers", top: 4)
      if appState.aiCredentials.isEmpty { DeskSettingNote("Without one, everything still works. Speech, photos and long notes are sorted better with one.").padding(.vertical, 8) }
      ForEach(Array(appState.aiCredentials.enumerated()), id: \.element.id) { i, key in row(key, isFirst: i == 0) }
      if form == nil {
        Button("Add a provider") { show(KeyForm()) }.buttonStyle(DeskQuietStyle(height: 36)).padding(.leading, -12)
      } else {
        DeskKeyForm(form: Binding(get: { form ?? KeyForm() }, set: { form = $0 })) { show(nil) }.padding(.top, 8)
      }
      voice
      DeskHeading("Weekly review")
      DeskSettingSwitch(title: "Let the review read my journal", note: "On this device only. When on, moods, tags and words from it can be quoted in the review, and go to your AI provider with the rest of the week", isFirst: true, isOn: $appState.reviewUsesJournal)
    }
    .confirmationDialog("Remove \(removing?.name ?? "this key")?", isPresented: Binding(get: { removing != nil }, set: { if !$0 { removing = nil } }), titleVisibility: .visible, presenting: removing) { key in
      Button("Remove", role: .destructive) { Task { await appState.deleteAICredential(id: key.id) } }
    } message: { _ in Text("The key is deleted from the keychain. You would have to paste it again.") }
  }

  private func row(_ key: AICredentialEntity, isFirst: Bool) -> some View {
    let place = SettingsWords.place(key), used = key.totalRequests == 0 ? "not used yet" : "\(key.totalRequests.formatted()) requests"
    let note = (place == key.name ? [used] : [place, used]).joined(separator: ", ")
    return DeskSettingRow(title: key.name, note: note.prefix(1).uppercased() + note.dropFirst(), isFirst: isFirst) {
      DeskPick(name: "Model of \(key.name)", choices: SettingsWords.models(key, catalogue: appState.aiModelCatalog), selected: key.modelPreference ?? "", width: 270) { model in Task { await appState.updateAICredentialModel(id: key.id, modelPreference: model) } }
      HStack(spacing: 0) {
        if appState.aiModelRefreshesInFlight.contains(key.id) { ProgressView().controlSize(.small).frame(width: 28, height: 28) } else {
          DeskIconButton(icon: .repeats, label: "Look for new models of \(key.name)", size: 28, iconSize: 15, hint: "Look for new models") { Task { await appState.refreshAICredentialModels(id: key.id) } }
        }
        DeskIconButton(icon: .bin, label: "Remove \(key.name)", size: 28, iconSize: 16, hint: "Remove") { removing = key }
      }
      DeskSwitch(name: "Use \(key.name)", isOn: key.enabled) { on in Task { await appState.updateAICredentialEnabled(id: key.id, enabled: on) } }
    }
  }

  // MARK: Voice

  @ViewBuilder
  private var voice: some View {
    let source = VoiceTranscriptionSource.resolve(stored: voiceSource, credentials: appState.aiCredentials), keys = VoiceTranscriptionSource.transcribingKeys(in: appState.aiCredentials)
    let model = VoiceTranscriptionModel(rawValue: voiceModel) ?? .gpt4oTranscribe
    let key: AICredentialEntity? = { if case .key(let id) = source { keys.first { $0.id == id } } else { nil } }()
    DeskHeading("Voice")
    DeskSettingRow(title: "Turn speech into words with", note: key == nil ? "On \(device)" : "Apple dictation steps in if it cannot be reached", isFirst: true) {
      DeskPick(name: "Turn speech into words with", choices: [("Apple dictation", VoiceTranscriptionSource.appleDictation.storedValue)] + keys.map { ($0.name, VoiceTranscriptionSource.key(id: $0.id).storedValue) }, selected: key.map { VoiceTranscriptionSource.key(id: $0.id).storedValue } ?? VoiceTranscriptionSource.appleDictation.storedValue) { voiceSource = $0 }
    }
    if let key {
      let status = isTesting ? VoiceKeyTestStatus.testing : VoiceTranscriptionSettings.testStatus(credentialID: key.id, model: model)
      DeskSettingRow(title: "Quality", note: String(format: "$%.3f a minute", model.usdPerMinute)) {
        DeskPick(name: "Quality", choices: VoiceTranscriptionModel.allCases.map { (SettingsWords.title($0), $0) }, selected: model) { voiceModel = $0.rawValue }
      }
      DeskSettingRow(title: "Does it work?", note: said(status), isProblem: { if case .failed = status { true } else { false } }()) {
        Button("Test") { test(key, model) }.buttonStyle(DeskEdgeStyle()).disabled(isTesting)
      }
    } else if !appState.aiCredentials.contains(where: { $0.provider == .openai }), form == nil {
      Button("Add an OpenAI key for better words") {
        var new = KeyForm()
        new.provider = .openai
        show(new)
      }
      .buttonStyle(DeskQuietStyle(look: .faint, height: 34, padding: 0))
    }
    DeskSettingRow(title: "Words it should know", note: "Names and terms, with commas between them") {
      DeskRingField(id: .own("voice-words"), placeholder: "Meera, Northwind, Alfama", text: $vocabulary).frame(width: 250)
    }
    DeskSettingNote(SettingsWords.voicePrivacy(key: key, sorter: AppState.preferredCredential(in: appState.aiCredentials, activeProvider: appState.aiSettings.activeProvider), device: device)).padding(.top, 6)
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

private struct DeskKeyForm: View {
  @EnvironmentObject private var appState: AppState
  @Binding var form: KeyForm
  let close: () -> Void
  @State private var isAdding = false

  private var cannotAdd: Bool { isAdding || form.isTaken(besides: appState.aiCredentials) }

  var body: some View {
    VStack(alignment: .leading, spacing: 10) {
      DeskSegments(choices: SettingsWords.providers.map { (SettingsWords.name($0), $0) }, selected: form.provider) { form.provider = $0 }
      if form.provider == .custom {
        DeskRingField(id: .own("key-domain"), placeholder: "https://example.com/llm/", text: $form.domain)
        DeskSettingNote("Any service that speaks the OpenAI API.")
      }
      HStack(spacing: 8) {
        DeskSecretField(placeholder: "Paste the key", text: $form.key)
        DeskRingField(id: .own("key-name"), placeholder: "A name, if you like", text: $form.name).frame(width: 160)
      }
      switch form.check {
      case .good(let models):
        HStack(spacing: 10) {
          Text("The key works, with \(models.count) model\(models.count == 1 ? "" : "s")").look(DeskText.body).foregroundStyle(DeskLook.ink)
          if !models.isEmpty { DeskPick(name: "Model", choices: [("Default model", "")] + models.map { ($0, $0) }, selected: form.model, width: 270) { form.model = $0 } }
        }
      case .bad(let why): DeskSettingNote(why, isProblem: true)
      case .checking: DeskSettingNote("Checking…")
      case .none: DeskSettingNote("It is kept in the keychain.")
      }
      if form.isTaken(besides: appState.aiCredentials), !isAdding { DeskSettingNote("There is already one with that name", isProblem: true) }
      HStack(spacing: 4) {
        if case .good = form.check { Button("Add", action: add).buttonStyle(DeskQuietStyle(look: .strong)).disabled(cannotAdd) } else {
          Button("Check it") {
            form.check = .checking
            Task {
              let asked = form, result = await appState.check(asked)
              if form.key == asked.key, form.provider == asked.provider { form.check = result }
            }
          }
          .buttonStyle(DeskQuietStyle(look: .strong)).disabled(!form.isComplete || form.check == .checking)
          if case .bad = form.check { Button("Add anyway", action: add).buttonStyle(DeskQuietStyle()).disabled(cannotAdd) }
        }
        Button("Cancel") {
          form.key = ""
          close()
        }
        .buttonStyle(DeskQuietStyle(look: .faint))
      }
    }
    .padding(14)
    .background(DeskLook.raised, in: RoundedRectangle(cornerRadius: 10, style: .continuous))
  }

  private func add() {
    isAdding = true
    let adding = form
    // Emptied first, so that nothing secret is left in a field that goes away.
    form.key = ""
    Task {
      if await appState.add(adding) { close() } else { form = adding }
      isAdding = false
    }
  }
}
