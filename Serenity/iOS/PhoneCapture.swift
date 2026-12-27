#if os(iOS)
import AVFoundation
import PhotosUI
import Speech
import SwiftUI

/// The sheet behind the round button: saying it, typing it, a photo, and "here is where it goes".
/// Nothing is saved until that is confirmed, except one line typed with no AI provider.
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
  /// What was just saved, so Today can go to it.
  @Published private(set) var added: [String] = []
  /// Started by holding the button, so letting go sorts it; a tap start shows Stop and sort instead.
  @Published private(set) var holding = false
  @Published var armedToCancel = false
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
  var isRecordingFromBar: Bool { phase == .listening && holding }
  var hasProvider: Bool { appState?.defaultQuickCaptureCredentialID != nil }

  func openTyping() {
    guard phase == .hidden || phase == .review || isFailed else { return }
    phase = .typing
  }

  /// A tap listens when there is a provider to sort what it hears; otherwise it types.
  func tapped() {
    switch phase {
    case .hidden:
      if hasProvider { Task { await beginListening(holding: false) } } else { openTyping() }
    case .typing, .failed:
      Task { await beginListening(holding: false) }
    case .listening where !holding:
      finish()
    default:
      break
    }
  }

  func beginListening(holding: Bool) async {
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
    armedToCancel = false
    source = .voice
    phase = .listening
    PhoneHaptics.holdStart()
  }

  /// Listening gives way to the keyboard, with what was heard so far already typed.
  func typeInstead() {
    let heard = live.text
    recorder.cancel()
    live.stop()
    holding = false
    if text.isEmpty { text = heard }
    phase = .typing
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
    let liveText = live.text
    live.stop()
    holding = false
    guard let url = recorder.stop(), let appState else {
      close()
      return
    }
    phase = .working("Writing it down")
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
    guard hasProvider else { return addTyped(typed) }
    await sort(typed)
  }

  /// Read on the phone: one task goes straight in, a goal check-in is shown first.
  private func addTyped(_ typed: String) {
    items = placed(VoiceGoalMatcher.split(typed, goals: appState?.voiceCaptureContext.goals ?? []), readsDates: true)
    transcript = typed
    if items.count == 1, items[0].kind == .task { save() } else { phase = .review }
  }

  /// A task with no day goes on today, where it can be seen and moved.
  private func placed(_ found: [VoiceCaptureItem], readsDates: Bool = false) -> [VoiceCaptureItem] {
    found.map { item in
      var item = item
      guard item.kind == .task else { return item }
      if readsDates, item.dueDate == nil {
        let read = QuickCaptureDateParser.parse(item.text)
        if let due = read.dueDate { (item.text, item.dueDate, item.hasTime) = (read.title, due, read.hasTime) }
      }
      if item.minutes == nil { (item.text, item.minutes) = TaskLength.read(item.text) }
      if item.dueDate == nil { item.dueDate = Calendar.current.startOfDay(for: Date()) }
      item.text = item.text.prefix(1).uppercased() + item.text.dropFirst()
      return item
    }
  }

  func save() {
    guard let appState, !saving else { return }
    saving = true
    let chosen = items.filter(\.include)
    let tag: String
    switch source {
    case .typed: tag = "capture"
    case .voice: tag = "voice"
    case .photo: tag = "photo"
    }
    let message = chosen.count > 1 ? "\(chosen.count) things in place" : chosen.first?.kind == .task ? "Added" : "Done"
    Task {
      await appState.undoable(message, appState.undoSubjects(of: chosen)) { _ = await appState.saveVoiceCaptureItems(chosen, tag: tag) }
      saving = false
      let new = chosen.filter { item in item.kind == .task && appState.tasks.contains { $0.id == item.id } }.map(\.id)
      if !new.isEmpty || appState.undoToast?.message == message { PhoneHaptics.success() }
      close()
      if !new.isEmpty { added = new }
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
    phase = .working(photos.count == 1 ? "Reading your photo" : "Reading your photos")
    do {
      let found = try await appState.readPhotoTasks(photos, instruction: instruction)
      guard session == current else { return }
      items = placed(found)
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
    phase = .working(source == .typed ? "Sorting it" : "Sorting what you said")
    do {
      items = placed(try await appState.splitVoiceCapture(transcript: heard))
    } catch {
      items = placed(VoiceGoalMatcher.split(heard, goals: appState.voiceCaptureContext.goals), readsDates: true)
      if hasProvider { splitProblem = "Your AI provider couldn't sort it, so goals were matched by unit and the rest is one task." }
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
  @State private var openItem: String?
  @Environment(\.accessibilityReduceMotion) private var reduceMotion

  init(model: PhoneCaptureModel) {
    self.model = model
    _recorder = ObservedObject(wrappedValue: model.recorder)
    _live = ObservedObject(wrappedValue: model.live)
  }

  var body: some View {
    ZStack(alignment: .bottom) {
      if !model.isHidden {
        Color(red: 0.043, green: 0.039, blue: 0.031).opacity(0.6)
          .ignoresSafeArea()
          .onTapGesture { if model.phase != .listening { model.close() } }
          .accessibilityHidden(true)
          .transition(.opacity)
        sheet.transition(.move(edge: .bottom))
      }
    }
    .animation(SerenityLook.Motion.calm(SerenityLook.Motion.capture, reduceMotion), value: model.phase)
    .photosPicker(
      isPresented: $showLibrary,
      selection: $picked,
      maxSelectionCount: max(1, CapturePhoto.limit - model.photos.count),
      matching: .images
    )
    .onChange(of: picked) { _, items in
      guard !items.isEmpty else { return }
      picked = []
      if model.phase == .listening { model.typeInstead() }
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
    if model.phase == .listening { model.typeInstead() }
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

  private var sheet: some View {
    VStack(alignment: .leading, spacing: 0) {
      switch model.phase {
      case .hidden: EmptyView()
      case .typing: typing
      case .listening: listening
      case .working(let label): working(label)
      case .review: review
      case .failed(let message): failed(message)
      }
    }
    .padding(.horizontal, 22)
    .padding(.top, 24)
    .padding(.bottom, model.isRecordingFromBar ? PhoneTabBarMetrics.reserved + 14 : 12)
    .frame(maxWidth: .infinity, alignment: .leading)
    .background {
      UnevenRoundedRectangle(topLeadingRadius: 32, topTrailingRadius: 32, style: .circular)
        .fill(PhoneLook.card)
        .ignoresSafeArea(edges: .bottom)
    }
    .accessibilityAddTraits(.isModal)
    .accessibilityAction(.escape) { if model.phase == .listening { model.cancelListening() } else { model.close() } }
  }

  private func heading(_ text: String, close: String? = "Cancel") -> some View {
    HStack {
      Text(text).look(PhoneText.note).foregroundStyle(PhoneLook.dim).accessibilityAddTraits(.isHeader)
      Spacer()
      if let close {
        Button(close) { if model.phase == .listening { model.cancelListening() } else { model.close() } }
          .buttonStyle(.plain)
          .look(PhoneText.note)
          .foregroundStyle(PhoneLook.dim)
          .frame(minHeight: 44)
          .contentShape(Rectangle())
          .padding(.vertical, -11)
      }
    }
  }

  // MARK: Saying it

  private var listening: some View {
    VStack(alignment: .leading, spacing: 0) {
      heading(appState.meetingFollowUp.map { "Anything from \($0.title)?" } ?? "Listening", close: model.isRecordingFromBar ? nil : "Cancel")
      Text(live.text.isEmpty ? (live.isRunning ? " " : "The words appear when you stop.") : live.text)
        .look(SerenityLook.TextStyle(size: 23, tracking: -0.02, scalesWith: .title2))
        .foregroundStyle(live.text.isEmpty ? PhoneLook.dim : PhoneLook.ink)
        .lineSpacing(3)
        .frame(maxWidth: .infinity, minHeight: 92, alignment: .topLeading)
        .fixedSize(horizontal: false, vertical: true)
        .padding(.top, 10)
        .padding(.bottom, 4)
        .animation(.easeOut(duration: 0.3), value: live.text)
        .accessibilityLabel(live.text.isEmpty ? "Listening" : "Heard so far: \(live.text)")
      if model.isRecordingFromBar {
        Text(model.armedToCancel ? "Let go to cancel" : "Let go when you're done").look(PhoneText.note).foregroundStyle(PhoneLook.dim).frame(maxWidth: .infinity)
      } else {
        PhoneVoiceBars(levels: recorder.levels, count: 36, height: 52)
          .foregroundStyle(PhoneLook.sun)
          .frame(maxWidth: .infinity, minHeight: 58)
        foot {
          Button("Type instead") { model.typeInstead() }.buttonStyle(PhoneGoStyle(quiet: true, wide: true))
          photoMenu { Text("Photo").look(PhoneText.row).foregroundStyle(PhoneLook.dim).padding(.horizontal, 10).frame(minHeight: 52).contentShape(Rectangle()) }
            .accessibilityLabel("From a photo")
          Button("Done") { model.finish() }.buttonStyle(PhoneGoStyle(wide: true))
        }
      }
    }
  }

  private func foot<Content: View>(@ViewBuilder _ content: () -> Content) -> some View {
    ViewThatFits(in: .horizontal) {
      HStack(spacing: 4) { content() }
      VStack(spacing: 4) { content() }
    }
    .padding(.top, 16)
  }

  // MARK: Typing it, or a photo

  private var typing: some View {
    VStack(alignment: .leading, spacing: 0) {
      if hasPhotos { photoStrip }
      TextField("", text: $model.text, prompt: Text(prompt).foregroundStyle(PhoneLook.dim), axis: .vertical)
        .look(SerenityLook.TextStyle(size: 19, tracking: -0.015))
        .foregroundStyle(PhoneLook.ink)
        .lineLimit(2...7)
        .focused($fieldFocused)
        .submitLabel(.send)
        // A field that wraps types a line break on Send instead of submitting.
        .onChange(of: model.text) { old, new in
          guard new == old + "\n" else { return }
          model.text = old
          Task { await model.submitTyped() }
        }
        .accessibilityLabel(prompt)
      if let problem = model.photoProblem {
        Text(problem).look(PhoneText.note).foregroundStyle(PhoneLook.late).fixedSize(horizontal: false, vertical: true).padding(.top, 8)
      } else if !model.hasProvider, !hasPhotos {
        understood.padding(.top, 4)
      }
      foot {
        if !hasPhotos {
          photoMenu { round(Image(systemName: "camera").font(.system(size: 18))) }.accessibilityLabel("From a photo")
        }
        Button { Task { await model.beginListening(holding: false) } } label: { round(SerenityIconView(.microphone)) }
          .buttonStyle(.plain)
          .accessibilityLabel("Say it instead")
        Button(hasPhotos ? "Read it" : model.hasProvider ? "Sort" : "Add") { Task { await model.submitTyped() } }
          .buttonStyle(PhoneGoStyle(wide: true))
          .disabled(!canSend)
          .padding(.leading, 6)
      }
    }
    .onAppear { fieldFocused = true }
  }

  private var prompt: String {
    if hasPhotos { return "What should Serenity do with it?" }
    return model.hasProvider ? "Anything, or several things" : "Call the dentist at 4pm"
  }

  private func round<Icon: View>(_ icon: Icon) -> some View {
    icon.foregroundStyle(PhoneLook.ink).frame(width: 52, height: 52).background(PhoneLook.ink.opacity(0.08), in: Circle()).contentShape(Circle())
  }

  /// What the phone reads in the line as it is typed: a time, a length.
  @ViewBuilder
  private var understood: some View {
    let typed = model.text.trimmingCharacters(in: .whitespacesAndNewlines)
    HStack(spacing: 7) {
      if !typed.isEmpty {
        let (rest, minutes) = TaskLength.read(typed), read = QuickCaptureDateParser.parse(rest)
        chip(PhoneCaptureWords.day(read.dueDate, hasTime: read.hasTime))
        chip(PhoneClock.length(Double(minutes ?? Int(TaskLength.usualMinutes))))
      }
    }
    .frame(minHeight: 36, alignment: .leading)
  }

  private func chip(_ text: String) -> some View {
    Text(text).look(PhoneText.detail).foregroundStyle(PhoneLook.ink).padding(.horizontal, 13).padding(.vertical, 7).background(PhoneLook.ink.opacity(0.08), in: Capsule())
  }

  private var canSend: Bool {
    guard !model.loadingPhotos else { return false }
    return !model.photos.isEmpty || !model.text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
  }

  private var photoStrip: some View {
    ScrollView(.horizontal, showsIndicators: false) {
      HStack(spacing: 14) {
        ForEach(model.photos) { photo in
          CapturePhotoThumbnail(photo: photo, size: CGSize(width: 132, height: 99)) { model.photos.removeAll { $0 == photo } }
        }
        if model.loadingPhotos {
          ProgressView().frame(width: 72, height: 99)
        } else if model.photos.count < CapturePhoto.limit {
          photoMenu {
            SerenityIconView(.plus)
              .foregroundStyle(PhoneLook.dim)
              .frame(width: 72, height: 99)
              .background(PhoneLook.ink.opacity(0.06), in: RoundedRectangle(cornerRadius: 12, style: .continuous))
              .contentShape(Rectangle())
          }
          .accessibilityLabel("Add another photo")
        }
      }
      // Room for the remove buttons, which hang past the corners.
      .padding(.top, 12)
      .padding(.trailing, 16)
    }
    .padding(.top, -12)
    .padding(.bottom, 14)
  }

  private func working(_ label: String) -> some View {
    VStack(alignment: .leading, spacing: 16) {
      heading(label)
      if let photo = model.photos.first {
        PhoneBreathing { CapturePhotoThumbnail(photo: photo, size: CGSize(width: 240, height: 180)) }
          .frame(maxWidth: .infinity)
      } else {
        PhoneBreathing {
          Text(model.transcript.isEmpty ? live.text : model.transcript)
            .look(SerenityLook.TextStyle(size: 23, tracking: -0.02, scalesWith: .title2))
            .foregroundStyle(PhoneLook.ink)
            .lineLimit(6)
        }
        .frame(maxWidth: .infinity, minHeight: 150, alignment: .topLeading)
      }
    }
    .padding(.bottom, 20)
  }

  private func failed(_ message: String) -> some View {
    VStack(alignment: .leading, spacing: 0) {
      heading("That didn't work")
      Text(message).look(PhoneText.body).foregroundStyle(PhoneLook.ink).fixedSize(horizontal: false, vertical: true).padding(.top, 12)
      foot {
        Button("Type instead") { model.openTyping() }.buttonStyle(PhoneGoStyle(quiet: true, wide: true))
        Button("Try again") { Task { await model.beginListening(holding: false) } }.buttonStyle(PhoneGoStyle(wide: true))
      }
    }
  }

  // MARK: Here is where it goes

  private var review: some View {
    let count = model.items.filter(\.include).count
    return VStack(alignment: .leading, spacing: 0) {
      heading(model.items.isEmpty ? "Nothing in that to keep" : "Here is where it goes")
      if let note = model.splitProblem ?? model.engineNote {
        Text(note).look(PhoneText.detail).foregroundStyle(PhoneLook.dim).fixedSize(horizontal: false, vertical: true).padding(.top, 6)
      }
      ViewThatFits(in: .vertical) {
        found
        ScrollView { found }.scrollDismissesKeyboard(.interactively)
      }
      .padding(.top, 4)
      foot {
        Button(model.source == .voice ? "Again" : "Change it") { model.again() }.buttonStyle(PhoneGoStyle(quiet: true, wide: true))
        Button(count > 1 ? "Add all \(count)" : "Add") { model.save() }
          .buttonStyle(PhoneGoStyle(wide: true))
          .disabled(model.saving || count == 0)
      }
    }
    .onAppear { openItem = nil }
  }

  private var found: some View {
    VStack(spacing: 0) {
      ForEach(Array($model.items.enumerated()), id: \.element.id) { i, $item in
        PhoneFoundRow(item: $item, index: i, tasksOnly: model.source == .photo, isOpen: openItem == item.id) {
          withAnimation(SerenityLook.Motion.calm(SerenityLook.Motion.row, reduceMotion)) { openItem = openItem == item.id ? nil : item.id }
        }
      }
    }
  }
}

enum PhoneCaptureWords {
  static func day(_ date: Date?, hasTime: Bool) -> String {
    guard let date else { return "Any time today" }
    let calendar = Calendar.current
    let day = calendar.isDateInToday(date) ? "Today" : calendar.isDateInTomorrow(date) ? "Tomorrow" : date.formatted(.dateTime.weekday(.abbreviated).day().month(.abbreviated))
    guard hasTime else { return calendar.isDateInToday(date) ? "Any time today" : day }
    let parts = calendar.dateComponents([.hour, .minute], from: date)
    return "\(day), \(PhoneClock.text(hour: Double(parts.hour ?? 0) + Double(parts.minute ?? 0) / 60))"
  }
}

/// The voice as bars: as loud as you are, still when you are quiet.
struct PhoneVoiceBars: View {
  let levels: [Double]
  let count: Int
  let height: CGFloat

  var body: some View {
    let recent = Array(levels.suffix(count))
    HStack(spacing: 4) {
      ForEach(Array(recent.enumerated()), id: \.offset) { i, level in
        // Tallest in the middle, as a voice sits in a sentence.
        let place = 1 - abs(Double(i) - Double(recent.count - 1) / 2) / (Double(recent.count) * 0.72)
        Capsule().frame(width: 3, height: max(4, height * min(1, level * (0.55 + place * 0.6))))
      }
    }
    .frame(height: height)
    .animation(.linear(duration: 0.09), value: recent)
    .accessibilityHidden(true)
  }
}

/// Fades gently in and out while something is being worked out.
private struct PhoneBreathing<Content: View>: View {
  @ViewBuilder let content: Content
  @State private var dim = false
  @Environment(\.accessibilityReduceMotion) private var reduceMotion

  var body: some View {
    content
      .opacity(dim ? 0.45 : 1)
      .onAppear {
        guard !reduceMotion else { return }
        withAnimation(.easeInOut(duration: 0.9).repeatForever(autoreverses: true)) { dim = true }
      }
  }
}

/// One thing it found: a mark, the words, and where it goes. Opens in place to be changed.
private struct PhoneFoundRow: View {
  @EnvironmentObject private var appState: AppState
  @Binding var item: VoiceCaptureItem
  let index: Int
  let tasksOnly: Bool
  let isOpen: Bool
  let toggle: () -> Void

  @State private var shown = false
  @Environment(\.accessibilityReduceMotion) private var reduceMotion

  var body: some View {
    let context = appState.voiceCaptureContext
    VStack(alignment: .leading, spacing: 0) {
      Button(action: toggle) {
        HStack(spacing: 8) {
          SerenityIconView(icon, size: 18, line: 2).foregroundStyle(PhoneLook.sun).frame(width: 24, alignment: .leading)
          Text(title(context)).look(PhoneText.row).foregroundStyle(PhoneLook.ink).multilineTextAlignment(.leading)
          Spacer(minLength: 8)
          Text(item.include ? place(context) : "Left out").look(PhoneText.detail).foregroundStyle(PhoneLook.dim).multilineTextAlignment(.trailing)
        }
        .padding(.vertical, 8)
        .frame(minHeight: 52)
        .contentShape(Rectangle())
      }
      .buttonStyle(.plain)
      .opacity(item.include ? 1 : 0.45)
      .accessibilityHint(isOpen ? "Closes" : "Opens to change it")
      if isOpen { editor(context).padding(.leading, 32).padding(.bottom, 14).transition(.opacity) }
      PhoneLook.hairline.frame(height: 1)
    }
    .opacity(shown ? 1 : 0)
    .offset(y: shown ? 0 : 12)
    .onAppear {
      withAnimation(SerenityLook.Motion.calm(SerenityLook.Motion.capture.delay(0.09 + Double(index) * 0.17), reduceMotion)) { shown = true }
    }
  }

  private var icon: SerenityIcon {
    switch item.kind {
    case .task: .plus
    case .journal: .phoneJournal
    case .goalCheckIn: .goals
    case .routineDone: .repeats
    case .taskDone: .tick
    }
  }

  private func title(_ context: VoiceCaptureContext) -> String {
    switch item.kind {
    case .task, .journal, .taskDone: return item.text
    case .goalCheckIn:
      let unit = context.goals.first { $0.id == item.goalId }?.unit ?? ""
      return "\(GoalReport.format(item.amount ?? 1)) \(unit)"
    case .routineDone: return context.routines.first { $0.id == item.routineId }?.title ?? item.text
    }
  }

  private func place(_ context: VoiceCaptureContext) -> String {
    switch item.kind {
    case .task:
      let day = item.dueDate == nil ? "No day yet" : PhoneCaptureWords.day(item.dueDate, hasTime: item.hasTime)
      return item.minutes.map { "\(day), \(PhoneClock.length(Double($0)))" } ?? day
    case .journal: return "Journal"
    case .goalCheckIn: return context.goals.first { $0.id == item.goalId }?.title ?? "Choose a goal"
    case .routineDone: return "Logged"
    case .taskDone: return "Done"
    }
  }

  @ViewBuilder
  private func editor(_ context: VoiceCaptureContext) -> some View {
    VStack(alignment: .leading, spacing: 10) {
      if item.kind != .taskDone {
        TextField(item.kind == .task || item.kind == .journal ? "What is it?" : "A note, if you like", text: $item.text, axis: .vertical)
          .look(PhoneText.body)
          .foregroundStyle(PhoneLook.ink)
          .lineLimit(1...6)
      }
      SerenityFlowLayout(spacing: 7) {
        switch item.kind {
        case .task:
          chip("Today", on: item.dueDate.map(Calendar.current.isDateInToday) ?? false) { move(to: Date()) }
          chip("Tomorrow", on: item.dueDate.map(Calendar.current.isDateInTomorrow) ?? false) { move(to: Snooze.tomorrow()) }
          chip("No day yet", on: item.dueDate == nil) { (item.dueDate, item.hasTime) = (nil, false) }
          Menu(context.projects.first { $0.id == item.projectId }?.name ?? "No project") {
            Button("No project") { item.projectId = nil }
            ForEach(context.projects, id: \.id) { project in Button(project.name) { item.projectId = project.id } }
          }
          .modifier(PhoneChip(isOn: item.projectId != nil))
        case .goalCheckIn:
          Menu(context.goals.first { $0.id == item.goalId }?.title ?? "Choose a goal") {
            ForEach(context.goals, id: \.id) { goal in Button(goal.title) { item.goalId = goal.id } }
          }
          .modifier(PhoneChip(isOn: true))
          TextField("Amount", value: $item.amount, format: .number).keyboardType(.decimalPad).frame(width: 64).modifier(PhoneChip(isOn: false))
        case .routineDone:
          Menu(context.routines.first { $0.id == item.routineId }?.title ?? "Choose a routine") {
            ForEach(context.routines, id: \.id) { routine in Button(routine.title) { item.routineId = routine.id } }
          }
          .modifier(PhoneChip(isOn: true))
        case .journal, .taskDone:
          EmptyView()
        }
        if !tasksOnly {
          Menu("Make it") {
            Button("A task") { change(to: .task, context) }
            Button("A journal line") { change(to: .journal, context) }
            if !context.goals.isEmpty { Button("A goal check-in") { change(to: .goalCheckIn, context) } }
            if !context.routines.isEmpty { Button("A routine done") { change(to: .routineDone, context) } }
          }
          .modifier(PhoneChip(isOn: false))
        }
        chip(item.include ? "Leave it out" : "Put it back", on: false) { item.include.toggle() }
      }
    }
  }

  private func chip(_ title: String, on: Bool, _ run: @escaping () -> Void) -> some View {
    Button(title) {
      PhoneHaptics.selection()
      run()
    }
    .buttonStyle(.plain)
    .modifier(PhoneChip(isOn: on))
  }

  /// Another day keeps the time that was said.
  private func move(to day: Date) {
    let calendar = Calendar.current, start = calendar.startOfDay(for: day)
    guard item.hasTime, let due = item.dueDate else {
      item.dueDate = start
      return
    }
    let parts = calendar.dateComponents([.hour, .minute], from: due)
    item.dueDate = calendar.date(bySettingHour: parts.hour ?? 0, minute: parts.minute ?? 0, second: 0, of: start)
  }

  private func change(to kind: VoiceCaptureItem.Kind, _ context: VoiceCaptureContext) {
    item.kind = kind
    if kind == .task, item.dueDate == nil { item.dueDate = Calendar.current.startOfDay(for: Date()) }
    if kind == .goalCheckIn, item.goalId == nil { item.goalId = context.goals.first?.id }
    if kind == .routineDone, item.routineId == nil { item.routineId = context.routines.first?.id }
  }
}

struct PhoneChip: ViewModifier {
  let isOn: Bool

  func body(content: Content) -> some View {
    content
      .look(PhoneText.button)
      .lineLimit(1)
      .foregroundStyle(isOn ? PhoneLook.onBar : PhoneLook.ink)
      .tint(isOn ? PhoneLook.onBar : PhoneLook.ink)
      .padding(.horizontal, 14)
      .frame(minHeight: 38)
      .background(isOn ? PhoneLook.bar : PhoneLook.ink.opacity(0.07), in: Capsule())
      .padding(.vertical, 3)
      .contentShape(Rectangle())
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
#endif
