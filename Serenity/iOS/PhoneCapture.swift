#if os(iOS)
import AVFoundation
import PhotosUI
import Speech
import SwiftUI

/// The capture surface behind the round button: typing, hold-to-talk with a live transcript,
/// and "what Serenity heard". Nothing is saved until the review is confirmed.
@MainActor
final class PhoneCaptureModel: ObservableObject {
  enum Phase: Equatable {
    case hidden
    case typing
    case listening
    case working(String)
    case review
    case failed(String)
  }

  enum Source {
    case typed
    case voice
    case photo
  }

  @Published var phase: Phase = .hidden
  @Published var text = ""
  @Published var items: [VoiceCaptureItem] = []
  @Published var transcript = ""
  @Published var engineNote: String?
  @Published var splitProblem: String?
  @Published var saving = false
  @Published var showTranscript = false
  /// Started by holding the button, so letting go sorts it; a tap start shows Stop and sort instead.
  @Published private(set) var holding = false
  /// The hold began on the tab bar's button, so the bar shows the recorder instead of the sheet.
  @Published private(set) var heldFromBar = false
  @Published var armedToCancel = false
  @Published private(set) var recordedSeconds: TimeInterval = 0
  @Published private(set) var source: Source = .voice
  @Published var photos: [CapturePhoto] = []
  @Published private(set) var loadingPhotos = false
  @Published var photoProblem: String?
  /// Changes when the sheet closes, so work still in flight does not bring it back.
  private var session = 0

  let recorder = VoiceRecorder()
  let live = LiveTranscriber()
  weak var appState: AppState?

  var isHidden: Bool { phase == .hidden }
  var isRecordingFromBar: Bool { phase == .listening && holding && heldFromBar }

  func openTyping() {
    guard phase == .hidden || phase == .review || isFailed else { return }
    phase = .typing
  }

  /// One tap entry for both the floating button and the sheet's microphone.
  func tapped() {
    switch phase {
    case .hidden:
      openTyping()
    case .typing, .failed:
      Task { await beginListening(holding: false) }
    case .listening where !holding:
      finish()
    default:
      break
    }
  }

  func beginListening(holding: Bool, fromBar: Bool = false) async {
    guard appState != nil, phase != .listening, !isWorking else { return }
    var holding = holding
    let micUndecided = AVAudioApplication.shared.recordPermission == .undetermined
    guard await VoiceRecorder.requestPermission() else {
      phase = .failed("Serenity doesn't have microphone access. Allow it in Settings › Serenity › Microphone, then try again.")
      return
    }
    if SFSpeechRecognizer.authorizationStatus() == .notDetermined {
      _ = await AppleSpeechTranscriber.requestPermission()
      holding = false
    }
    // A permission prompt ends the press, so carry on with Stop and sort instead of a hold.
    if micUndecided { holding = false }

    do {
      try recorder.start()
    } catch {
      phase = .failed("Recording could not start: \(error.localizedDescription)")
      return
    }
    live.start()
    self.holding = holding
    heldFromBar = fromBar
    armedToCancel = false
    source = .voice
    phase = .listening
    PhoneHaptics.holdStart()
  }

  func releaseHold(cancel: Bool) {
    guard phase == .listening, holding else { return }
    PhoneHaptics.holdRelease()
    if cancel {
      cancelListening()
    } else {
      finish()
    }
  }

  /// Attached photos outlive a cancelled recording; without any, cancelling closes the sheet.
  func cancelListening() {
    guard !photos.isEmpty else { return close() }
    recorder.cancel()
    live.stop()
    holding = false
    armedToCancel = false
    phase = .typing
  }

  func finish() {
    guard phase == .listening else { return }
    let current = session
    recordedSeconds = recorder.elapsed
    let liveText = live.text
    live.stop()
    holding = false
    guard let url = recorder.stop(), let appState else {
      close()
      return
    }
    phase = .working("Transcribing…")
    Task {
      defer { try? FileManager.default.removeItem(at: url) }
      do {
        let result = try await appState.transcribeVoiceCapture(fileURL: url)
        guard session == current else { return }
        engineNote = Self.engineNote(result)
        await understand(result.text)
      } catch where !liveText.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
        guard session == current else { return }
        engineNote = "Used the live transcript: \(error.localizedDescription)"
        await understand(liveText)
      } catch {
        guard session == current else { return }
        phase = .failed(error.localizedDescription)
      }
    }
  }

  func submitTyped() async {
    let typed = text.trimmingCharacters(in: .whitespacesAndNewlines)
    guard !loadingPhotos, !typed.isEmpty || !photos.isEmpty, let appState else { return }
    engineNote = nil
    if !photos.isEmpty {
      guard PhoneCaptureRoute.route(typed) == .review else {
        photoProblem = "Remove the photo to use /slack, /github or journal:."
        return
      }
      await readPhotos(typed)
      return
    }
    source = .typed
    if PhoneCaptureRoute.route(typed) == .command {
      close()
      if await appState.submitCapture(typed, credentialID: appState.defaultQuickCaptureCredentialID) {
        PhoneHaptics.success()
      }
      return
    }
    await sort(typed)
  }

  func save() {
    guard let appState, !saving else { return }
    saving = true
    let chosen = items
    let tag: String
    switch source {
    case .typed: tag = "capture"
    case .voice: tag = "voice"
    case .photo: tag = "photo"
    }
    Task {
      let saved = await appState.saveVoiceCaptureItems(chosen, tag: tag)
      saving = false
      if saved > 0 { PhoneHaptics.success() }
      close()
    }
  }

  func close() {
    appState?.meetingFollowUp = nil
    if recorder.isRecording { recorder.cancel() }
    live.stop()
    phase = .hidden
    holding = false
    armedToCancel = false
    text = ""
    items = []
    transcript = ""
    engineNote = nil
    splitProblem = nil
    showTranscript = false
    saving = false
    photos = []
    loadingPhotos = false
    photoProblem = nil
    session += 1
  }

  func attachPhotos(_ sources: [() async -> Data?]) async {
    guard !sources.isEmpty, !loadingPhotos else { return }
    let current = session
    loadingPhotos = true
    photoProblem = nil
    for source in sources.prefix(CapturePhoto.limit - photos.count) {
      let data = await source()
      var photo: CapturePhoto?
      if let data { photo = await CapturePhoto.prepare(data) }
      guard session == current else { return }
      if let photo {
        photos.append(photo)
      } else {
        photoProblem = "One of those couldn't be opened as a picture."
      }
    }
    loadingPhotos = false
  }

  /// Back to the keyboard with what was typed, or to the microphone for a recording.
  func again() {
    items = []
    splitProblem = nil
    phase = .typing
    if source == .voice {
      Task { await beginListening(holding: false) }
    }
  }

  private func understand(_ heard: String) async {
    if photos.isEmpty {
      await sort(heard)
    } else {
      await readPhotos(heard)
    }
  }

  /// A failure goes back to the sheet with the photos and the words still there.
  private func readPhotos(_ instruction: String) async {
    guard let appState else { return }
    let current = session
    source = .photo
    text = instruction
    transcript = instruction
    photoProblem = nil
    splitProblem = nil
    phase = .working(photos.count == 1 ? "Reading your photo…" : "Reading your photos…")
    do {
      let found = try await appState.readPhotoTasks(photos, instruction: instruction)
      guard session == current else { return }
      items = found
      if found.isEmpty { photoProblem = PhotoCaptureParser.nothingFound(photoCount: photos.count) }
      phase = found.isEmpty ? .typing : .review
    } catch {
      guard session == current else { return }
      photoProblem = error.localizedDescription
      phase = .typing
    }
  }

  private func sort(_ heard: String) async {
    guard let appState else { return }
    transcript = heard
    splitProblem = nil
    phase = .working("Sorting what you said…")
    do {
      items = try await appState.splitVoiceCapture(transcript: heard)
    } catch {
      items = VoiceGoalMatcher.split(heard, goals: appState.voiceCaptureContext.goals)
      splitProblem = "Couldn't sort it with your AI provider, so goal check-ins were matched by unit and the rest is one task you can edit."
    }
    phase = .review
  }

  private var isWorking: Bool {
    if case .working = phase { return true }
    return false
  }

  private var isFailed: Bool {
    if case .failed = phase { return true }
    return false
  }

  private static func engineNote(_ result: VoiceTranscript) -> String? {
    guard case .apple(let onDevice) = result.engine else { return nil }
    let base = onDevice ? "Transcribed on this iPhone" : "Transcribed by Apple dictation"
    return result.fallbackReason.map { "\(base) · \($0)" } ?? base
  }
}

/// On-device partial results while the button is held. Display only: the saved text still
/// comes from the recording, and if this cannot start the sheet shows the waveform alone.
@MainActor
final class LiveTranscriber: ObservableObject {
  @Published private(set) var text = ""
  @Published private(set) var isRunning = false

  private var engine: AVAudioEngine?
  private var request: SFSpeechAudioBufferRecognitionRequest?
  private var task: SFSpeechRecognitionTask?
  private var recognizer: SFSpeechRecognizer?

  func start() {
    text = ""
    guard SFSpeechRecognizer.authorizationStatus() == .authorized,
          let recognizer = SFSpeechRecognizer(), recognizer.isAvailable else { return }
    let request = SFSpeechAudioBufferRecognitionRequest()
    request.shouldReportPartialResults = true
    request.addsPunctuation = true
    if recognizer.supportsOnDeviceRecognition {
      request.requiresOnDeviceRecognition = true
    }

    let engine = AVAudioEngine()
    let input = engine.inputNode
    let format = input.outputFormat(forBus: 0)
    guard format.sampleRate > 0, format.channelCount > 0 else { return }
    input.installTap(onBus: 0, bufferSize: 1024, format: format) { buffer, _ in
      request.append(buffer)
    }
    engine.prepare()
    do {
      try engine.start()
    } catch {
      input.removeTap(onBus: 0)
      return
    }

    task = recognizer.recognitionTask(with: request) { [weak self] result, _ in
      guard let result else { return }
      let partial = result.bestTranscription.formattedString
      Task { @MainActor in
        guard let self, self.isRunning else { return }
        self.text = partial
      }
    }
    self.engine = engine
    self.request = request
    self.recognizer = recognizer
    isRunning = true
  }

  func stop() {
    guard isRunning else { return }
    isRunning = false
    engine?.stop()
    engine?.inputNode.removeTap(onBus: 0)
    request?.endAudio()
    task?.cancel()
    engine = nil
    request = nil
    task = nil
    recognizer = nil
  }
}

struct PhoneCaptureOverlay: View {
  @EnvironmentObject private var appState: AppState
  @ObservedObject var model: PhoneCaptureModel
  @ObservedObject private var recorder: VoiceRecorder
  @ObservedObject private var live: LiveTranscriber
  @FocusState private var fieldFocused: Bool
  @State private var showLibrary = false
  @State private var showCamera = false
  @State private var picked: [PhotosPickerItem] = []

  init(model: PhoneCaptureModel) {
    self.model = model
    _recorder = ObservedObject(wrappedValue: model.recorder)
    _live = ObservedObject(wrappedValue: model.live)
  }

  var body: some View {
    ZStack(alignment: .bottom) {
      Color.black.opacity(0.55)
        .ignoresSafeArea()
        .onTapGesture {
          if model.phase != .listening { model.close() }
        }
        .accessibilityHidden(true)

      sheet
    }
    .photosPicker(
      isPresented: $showLibrary,
      selection: $picked,
      maxSelectionCount: max(1, CapturePhoto.limit - model.photos.count),
      matching: .images
    )
    .onChange(of: picked) { _, items in
      guard !items.isEmpty else { return }
      picked = []
      Task { await model.attachPhotos(items.map { item in { try? await item.loadTransferable(type: Data.self) } }) }
    }
    .fullScreenCover(isPresented: $showCamera) {
      PhoneCamera { data in
        showCamera = false
        guard let data else { return }
        Task { await model.attachPhotos([{ data }]) }
      }
      .ignoresSafeArea()
    }
  }

  private func openCamera() {
    Task {
      if await AVCaptureDevice.requestAccess(for: .video) {
        showCamera = true
      } else {
        model.photoProblem = "Serenity doesn't have camera access. Allow it in Settings › Serenity › Camera, or choose a photo from your library."
      }
    }
  }

  private func photoMenu<Label: View>(@ViewBuilder label: () -> Label) -> some View {
    Menu {
      if UIImagePickerController.isSourceTypeAvailable(.camera) {
        Button("Take photo", systemImage: "camera", action: openCamera)
      }
      Button("Choose from library", systemImage: "photo.on.rectangle") { showLibrary = true }
    } label: {
      label()
    }
    .disabled(model.loadingPhotos)
  }

  private var hasPhotos: Bool { !model.photos.isEmpty || model.loadingPhotos }

  private var photoStrip: some View {
    ScrollView(.horizontal, showsIndicators: false) {
      HStack(spacing: 14) {
        ForEach(model.photos) { photo in
          CapturePhotoThumbnail(photo: photo, size: CGSize(width: 120, height: 90)) {
            model.photos.removeAll { $0 == photo }
          }
        }
        if model.loadingPhotos {
          ProgressView()
            .frame(width: 72, height: 90)
        } else if model.photos.count < CapturePhoto.limit {
          photoMenu {
            VStack(spacing: 4) {
              Image(systemName: "plus")
                .font(.system(size: 17, weight: .medium))
              Text("Add")
                .font(.system(size: 13))
            }
            .foregroundStyle(SerenityPalette.textSecondary)
            .frame(width: 72, height: 90)
            .overlay(
              RoundedRectangle(cornerRadius: 10, style: .continuous)
                .stroke(SerenityPalette.textSecondary.opacity(0.4), style: StrokeStyle(lineWidth: 1, dash: [4, 4]))
            )
            .contentShape(Rectangle())
          }
          .accessibilityLabel("Add another photo")
        }
      }
      // Room for the remove buttons, which hang past the corners.
      .padding(.top, 12)
      .padding(.trailing, 16)
    }
  }

  private var isReview: Bool { model.phase == .review }

  private var sheet: some View {
    VStack(alignment: .leading, spacing: 14) {
      Capsule()
        .fill(SerenityPalette.border)
        .frame(width: 36, height: 5)
        .frame(maxWidth: .infinity)
        .accessibilityHidden(true)

      header

      switch model.phase {
      case .hidden:
        EmptyView()
      case .typing:
        typingBody
      case .listening:
        listeningBody
      case .working(let label):
        HStack(spacing: 12) {
          ProgressView()
          Text(label)
            .font(SerenityType.bodyLarge)
            .foregroundStyle(SerenityPalette.textSecondary)
        }
        .frame(maxWidth: .infinity, minHeight: 180)
      case .review:
        reviewBody
      case .failed(let message):
        failedBody(message)
      }
    }
    .padding(.horizontal, 20)
    .padding(.top, 8)
    .padding(.bottom, model.isRecordingFromBar ? PhoneTabBarMetrics.reserved : 16)
    .frame(maxWidth: .infinity, maxHeight: isReview ? .infinity : nil, alignment: .top)
    .background(alignment: .top) {
      UnevenRoundedRectangle(topLeadingRadius: 28, topTrailingRadius: 28, style: .continuous)
        .fill(SerenityPalette.panelBackground)
        .overlay(
          UnevenRoundedRectangle(topLeadingRadius: 28, topTrailingRadius: 28, style: .continuous)
            .stroke(SerenityPalette.border, lineWidth: 1)
        )
        .ignoresSafeArea(edges: .bottom)
    }
    .padding(.top, isReview ? 12 : 0)
    .accessibilityAddTraits(.isModal)
  }

  private var header: some View {
    HStack(spacing: 10) {
      if !isReview {
        Circle()
          .fill(model.phase == .listening ? SerenityPalette.attention : SerenityPalette.textSecondary.opacity(0.5))
          .frame(width: 10, height: 10)
          .accessibilityHidden(true)
      }
      VStack(alignment: .leading, spacing: 2) {
        Text(title)
          .font(.system(size: isReview ? 20 : 17, weight: .semibold))
        if isReview {
          Text(reviewSubtitle)
            .font(SerenityType.body)
            .foregroundStyle(SerenityPalette.textSecondary)
        }
      }
      if model.phase == .listening, !model.isRecordingFromBar {
        Text(VoiceCaptureView.elapsedText(recorder.elapsed))
          .font(SerenityType.body)
          .monospacedDigit()
          .foregroundStyle(SerenityPalette.textSecondary)
      }
      Spacer()
      Button {
        model.close()
      } label: {
        Image(systemName: "xmark")
          .font(.system(size: 15, weight: .semibold))
          .foregroundStyle(SerenityPalette.textSecondary)
          .frame(width: 44, height: 44)
          .contentShape(Rectangle())
      }
      .buttonStyle(.plain)
      .padding(.trailing, -10)
      .accessibilityLabel(isReview ? "Discard and close" : "Close capture")
    }
  }

  private var title: String {
    if let meeting = appState.meetingFollowUp, model.phase == .listening {
      return "Anything from \(meeting.title)?"
    }
    switch model.phase {
    case .listening:
      return "Listening"
    case .review:
      let count = model.items.count
      if model.source == .photo {
        return count == 1 ? "1 task found" : "\(count) tasks found"
      }
      return count == 1 ? "1 thing heard" : "\(count) things heard"
    case .working:
      return "Working on it"
    default:
      return "Capture"
    }
  }

  private var reviewSubtitle: String {
    if let meeting = appState.meetingFollowUp {
      return "Each task notes it came from \(meeting.title). Nothing is saved yet."
    }
    if model.source == .photo {
      return "From your \(model.photos.count == 1 ? "photo" : "photos"). Nothing is saved yet."
    }
    if model.source == .typed {
      return "From what you typed. Nothing is saved yet."
    }
    return "From \(VoiceCaptureView.elapsedText(model.recordedSeconds)) of audio. Nothing is saved yet."
  }

  private var typingBody: some View {
    VStack(alignment: .leading, spacing: 14) {
      if hasPhotos { photoStrip }

      HStack(spacing: 8) {
        if !hasPhotos {
          photoMenu {
            Image(systemName: "camera")
              .font(.system(size: 18, weight: .medium))
              .foregroundStyle(SerenityPalette.accent)
              .frame(width: 44, height: 44)
              .contentShape(Rectangle())
          }
          .accessibilityLabel("Add a photo")
        }
        TextField(hasPhotos ? "What should Serenity do with it?" : "Type a task, a note, a check-in…", text: $model.text, axis: hasPhotos ? .vertical : .horizontal)
          .font(.system(size: 16))
          .lineLimit(hasPhotos ? 1...3 : 1...1)
          .focused($fieldFocused)
          .submitLabel(.send)
          .onSubmit { Task { await model.submitTyped() } }
          // A field that wraps types a line break on Send instead of submitting.
          .onChange(of: model.text) { old, new in
            guard hasPhotos, new == old + "\n" else { return }
            model.text = old
            Task { await model.submitTyped() }
          }
          .padding(.leading, hasPhotos ? 14 : 0)
          .frame(minHeight: 44)
        Button {
          Task { await model.submitTyped() }
        } label: {
          Image(systemName: "arrow.up")
            .font(.system(size: 17, weight: .bold))
            .foregroundStyle(SerenityPalette.primaryActionForeground)
            .frame(width: 44, height: 44)
            .background(SerenityPalette.primaryActionBackground, in: RoundedRectangle(cornerRadius: 12, style: .continuous))
        }
        .buttonStyle(.plain)
        .disabled(!canSend)
        .opacity(canSend ? 1 : 0.45)
        .accessibilityLabel(hasPhotos ? "Read the photo" : "Sort what I typed")
      }
      .padding(4)
      .background(SerenityPalette.inputBackground, in: RoundedRectangle(cornerRadius: 14, style: .continuous))
      .overlay(RoundedRectangle(cornerRadius: 14, style: .continuous).stroke(SerenityPalette.border, lineWidth: 1))

      if let problem = model.photoProblem {
        Text(problem)
          .font(SerenityType.body)
          .foregroundStyle(SerenityPalette.attention)
          .fixedSize(horizontal: false, vertical: true)
      } else {
        Text(hasPhotos
          ? "Say what to do with the photo, or send it on its own to get the tasks in it."
          : "Say several things at once: a task with a day, how far you ran, how you feel. Serenity sorts them before anything is saved.")
          .font(SerenityType.body)
          .foregroundStyle(SerenityPalette.textSecondary)
          .fixedSize(horizontal: false, vertical: true)
      }

      micArea(hint: hasPhotos ? "Or tap or hold to say it" : "Tap to talk, or hold and let go to sort", diameter: hasPhotos ? 72 : 104)

      if !hasPhotos {
        Text("Also on the Lock Screen and the Home Screen widget")
          .font(.system(size: 13))
          .foregroundStyle(SerenityPalette.textSecondary)
          .frame(maxWidth: .infinity)
      }
    }
    .onAppear { fieldFocused = true }
  }

  private var canSend: Bool {
    guard !model.loadingPhotos else { return false }
    return !model.photos.isEmpty || !model.text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
  }

  private var listeningBody: some View {
    VStack(alignment: .leading, spacing: 16) {
      if !model.isRecordingFromBar {
        HStack(alignment: .center, spacing: 3) {
          ForEach(Array(recorder.levels.suffix(40).enumerated()), id: \.offset) { _, level in
            Capsule()
              .fill(SerenityPalette.accent)
              .frame(maxWidth: .infinity)
              .frame(height: max(6, 64 * level))
          }
        }
        .frame(height: 64)
        .animation(.linear(duration: 0.08), value: recorder.levels)
        .accessibilityHidden(true)
      }

      Text(live.text.isEmpty ? (live.isRunning ? "Listening…" : "Recording. The words appear after you stop.") : live.text)
        .font(.system(size: 18))
        .foregroundStyle(live.text.isEmpty ? SerenityPalette.textSecondary : SerenityPalette.textPrimary)
        .lineSpacing(3)
        .frame(maxWidth: .infinity, minHeight: 90, alignment: .topLeading)
        .fixedSize(horizontal: false, vertical: true)
        .accessibilityLabel(live.text.isEmpty ? "Listening" : "Heard so far: \(live.text)")

      if model.isRecordingFromBar {
        micHint(model.armedToCancel ? "Release to cancel" : "Release to sort")
          .frame(maxWidth: .infinity)
      } else {
        micArea(hint: model.holding
          ? (model.armedToCancel ? "Release to cancel" : "Release to sort · slide away to cancel")
          : "Tap the button or Stop and sort when you're done")
      }

      if !model.holding {
        HStack(spacing: 10) {
          Button("Cancel") { model.cancelListening() }
            .buttonStyle(SerenitySecondaryButtonStyle())
            .frame(maxWidth: .infinity)
          Button("Stop and sort") { model.finish() }
            .buttonStyle(SerenityPrimaryButtonStyle())
            .frame(maxWidth: .infinity)
            .layoutPriority(1)
        }
      }
    }
  }

  private func micArea(hint: String, diameter: CGFloat = 104) -> some View {
    VStack(spacing: 10) {
      PhoneCaptureButton(
        model: model,
        diameter: diameter,
        symbol: model.phase == .listening && !model.holding ? "stop.fill" : "mic.fill"
      )
      .overlay(
        Circle()
          .stroke(SerenityPalette.accent.opacity(model.phase == .listening ? 0.22 : 0), lineWidth: 14)
          .padding(-10)
          .allowsHitTesting(false)
      )
      micHint(hint)
    }
    .frame(maxWidth: .infinity)
    .padding(.vertical, 6)
  }

  private func micHint(_ hint: String) -> some View {
    Text(hint)
      .font(SerenityType.body)
      .foregroundStyle(model.armedToCancel ? SerenityPalette.attention : SerenityPalette.textSecondary)
  }

  private var reviewBody: some View {
    VStack(alignment: .leading, spacing: 10) {
      ScrollView {
        VStack(alignment: .leading, spacing: 10) {
          if model.source == .photo {
            photoRequest
          }
          if let note = model.engineNote {
            Label(note, systemImage: "waveform")
              .font(SerenityType.body)
              .foregroundStyle(SerenityPalette.textSecondary)
          }
          if let problem = model.splitProblem {
            Text(problem)
              .font(SerenityType.body)
              .foregroundStyle(SerenityPalette.attention)
              .fixedSize(horizontal: false, vertical: true)
          }
          if model.items.isEmpty {
            Text("Nothing to save from that.")
              .font(SerenityType.bodyLarge)
              .foregroundStyle(SerenityPalette.textSecondary)
          }
          ForEach($model.items) { $item in
            PhoneHeardItemCard(item: $item, tasksOnly: model.source == .photo)
          }

          if model.source != .photo {
            Button(model.showTranscript ? "Hide transcript" : (model.source == .typed ? "Show what you typed" : "Show transcript")) {
              model.showTranscript.toggle()
            }
            .font(SerenityType.bodyMedium)
            .foregroundStyle(SerenityPalette.accent)
            .frame(minHeight: 44)

            if model.showTranscript {
              Text(model.transcript)
                .font(SerenityType.body)
                .foregroundStyle(SerenityPalette.textSecondary)
                .textSelection(.enabled)
                .fixedSize(horizontal: false, vertical: true)
            }
          }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
      }
      .scrollDismissesKeyboard(.interactively)

      HStack(spacing: 10) {
        Button(againTitle) { model.again() }
          .buttonStyle(SerenitySecondaryButtonStyle())
          .frame(maxWidth: .infinity)
        Button(saveTitle) { model.save() }
          .buttonStyle(SerenityPrimaryButtonStyle())
          .frame(maxWidth: .infinity)
          .disabled(model.saving || !model.items.contains(where: \.include))
      }
    }
  }

  private var photoRequest: some View {
    HStack(alignment: .top, spacing: 12) {
      ForEach(model.photos.prefix(2)) { photo in
        CapturePhotoThumbnail(photo: photo, size: CGSize(width: 92, height: 69))
      }
      if !model.transcript.isEmpty {
        Text("“\(model.transcript)”")
          .font(SerenityType.body)
          .foregroundStyle(SerenityPalette.textSecondary)
          .lineLimit(4)
      }
    }
  }

  private var againTitle: String {
    switch model.source {
    case .typed: return "Edit text"
    case .voice: return "Record again"
    case .photo: return "Edit request"
    }
  }

  private var saveTitle: String {
    let count = model.items.filter(\.include).count
    return count == 1 ? "Save 1" : "Save \(count)"
  }

  private func failedBody(_ message: String) -> some View {
    VStack(alignment: .leading, spacing: 14) {
      Text(message)
        .font(SerenityType.bodyLarge)
        .fixedSize(horizontal: false, vertical: true)
      HStack(spacing: 10) {
        Button("Close") { model.close() }
          .buttonStyle(SerenitySecondaryButtonStyle())
          .frame(maxWidth: .infinity)
        Button("Try again") { model.tapped() }
          .buttonStyle(SerenityPrimaryButtonStyle())
          .frame(maxWidth: .infinity)
      }
    }
  }
}

private struct PhoneCamera: UIViewControllerRepresentable {
  /// Nil when the person backs out without a picture.
  let onFinish: (Data?) -> Void

  func makeCoordinator() -> Coordinator { Coordinator(onFinish: onFinish) }

  func makeUIViewController(context: Context) -> UIImagePickerController {
    let picker = UIImagePickerController()
    picker.sourceType = .camera
    picker.delegate = context.coordinator
    return picker
  }

  func updateUIViewController(_ picker: UIImagePickerController, context: Context) {}

  final class Coordinator: NSObject, UIImagePickerControllerDelegate, UINavigationControllerDelegate {
    let onFinish: (Data?) -> Void

    init(onFinish: @escaping (Data?) -> Void) { self.onFinish = onFinish }

    func imagePickerController(_ picker: UIImagePickerController, didFinishPickingMediaWithInfo info: [UIImagePickerController.InfoKey: Any]) {
      onFinish((info[.originalImage] as? UIImage)?.jpegData(compressionQuality: 0.95))
    }

    func imagePickerControllerDidCancel(_ picker: UIImagePickerController) { onFinish(nil) }
  }
}

/// One guess in "what Serenity heard": kind, editable text and the details it picked up.
private struct PhoneHeardItemCard: View {
  @EnvironmentObject private var appState: AppState
  @Binding var item: VoiceCaptureItem
  var tasksOnly = false

  var body: some View {
    let context = appState.voiceCaptureContext
    HStack(alignment: .top, spacing: 4) {
      Button {
        item.include.toggle()
        PhoneHaptics.tick()
      } label: {
        SerenityCheckbox(isOn: item.include, size: 22)
          .frame(width: 44, height: 44)
          .contentShape(Rectangle())
      }
      .buttonStyle(.plain)
      .padding(.leading, -8)
      .accessibilityLabel(item.include ? "Leave out: \(item.text)" : "Include: \(item.text)")

      VStack(alignment: .leading, spacing: 8) {
        HStack {
          Text(kindTitle(item.kind).uppercased())
            .font(.system(size: 11, weight: .semibold))
            .tracking(0.8)
            .foregroundStyle(SerenityPalette.textSecondary)
          Spacer()
          if !tasksOnly {
            Menu {
              ForEach(availableKinds(context), id: \.self) { kind in
                Button(kindTitle(kind)) { change(to: kind, context: context) }
              }
            } label: {
              Text("Change")
                .font(SerenityType.bodyMedium)
                .foregroundStyle(SerenityPalette.accent)
                .frame(minHeight: 32)
            }
            .accessibilityLabel("Change what this is")
          }
        }

        TextField(placeholder, text: $item.text, axis: .vertical)
          .font(.system(size: 16, weight: .medium))
          .lineLimit(1...6)

        SerenityFlowLayout(spacing: 6) {
          chips(context)
        }
      }
      .padding(.top, 10)
    }
    .padding(.horizontal, 14)
    .padding(.bottom, 12)
    .background(SerenityPalette.innerCardBackground, in: RoundedRectangle(cornerRadius: 16, style: .continuous))
    .overlay(RoundedRectangle(cornerRadius: 16, style: .continuous).stroke(SerenityPalette.thinBorder, lineWidth: 1))
    .opacity(item.include ? 1 : 0.55)
  }

  @ViewBuilder
  private func chips(_ context: VoiceCaptureContext) -> some View {
    switch item.kind {
    case .task:
      if let due = item.dueDate {
        chip {
          HStack(spacing: 6) {
            Text(item.hasTime
              ? due.formatted(.dateTime.weekday(.abbreviated).day().month(.abbreviated).hour().minute())
              : due.formatted(.dateTime.weekday(.abbreviated).day().month(.abbreviated)))
            Button {
              item.dueDate = nil
              item.hasTime = false
            } label: {
              Image(systemName: "xmark.circle.fill")
            }
            .buttonStyle(.plain)
            .accessibilityLabel("Remove date")
          }
        }
      }
      Menu {
        Button("No project") { item.projectId = nil }
        ForEach(context.projects, id: \.id) { project in
          Button(project.name) { item.projectId = project.id }
        }
      } label: {
        chip { Text(context.projects.first { $0.id == item.projectId }?.name ?? "No project") }
      }
    case .journal:
      EmptyView()
    case .goalCheckIn:
      Menu {
        ForEach(context.goals, id: \.id) { goal in
          Button(goal.title) { item.goalId = goal.id }
        }
      } label: {
        chip { Text(context.goals.first { $0.id == item.goalId }?.title ?? "Choose a goal") }
      }
      chip {
        HStack(spacing: 4) {
          TextField("Amount", value: $item.amount, format: .number)
            .keyboardType(.decimalPad)
            .frame(width: 64)
          if let unit = context.goals.first(where: { $0.id == item.goalId })?.unit, !unit.isEmpty {
            Text(unit)
          }
        }
      }
    case .routineDone:
      Menu {
        ForEach(context.routines, id: \.id) { routine in
          Button(routine.title) { item.routineId = routine.id }
        }
      } label: {
        chip { Text(context.routines.first { $0.id == item.routineId }?.title ?? "Choose a routine") }
      }
    }
  }

  private func chip<Content: View>(@ViewBuilder _ content: () -> Content) -> some View {
    content()
      .font(SerenityType.body)
      .foregroundStyle(SerenityPalette.textPrimary)
      .padding(.horizontal, 10)
      .frame(minHeight: 32)
      .background(SerenityPalette.panelBackgroundRaised, in: Capsule())
  }

  private var placeholder: String {
    switch item.kind {
    case .task: return "Task"
    case .journal: return "Journal line"
    case .goalCheckIn, .routineDone: return "Note (optional)"
    }
  }

  private func kindTitle(_ kind: VoiceCaptureItem.Kind) -> String {
    switch kind {
    case .task: return "Task"
    case .journal: return "Journal"
    case .goalCheckIn: return "Goal check-in"
    case .routineDone: return "Routine done"
    }
  }

  private func availableKinds(_ context: VoiceCaptureContext) -> [VoiceCaptureItem.Kind] {
    var kinds: [VoiceCaptureItem.Kind] = [.task, .journal]
    if !context.goals.isEmpty { kinds.append(.goalCheckIn) }
    if !context.routines.isEmpty { kinds.append(.routineDone) }
    return kinds
  }

  private func change(to kind: VoiceCaptureItem.Kind, context: VoiceCaptureContext) {
    item.kind = kind
    if kind == .goalCheckIn, item.goalId == nil { item.goalId = context.goals.first?.id }
    if kind == .routineDone, item.routineId == nil { item.routineId = context.routines.first?.id }
  }
}
#endif
