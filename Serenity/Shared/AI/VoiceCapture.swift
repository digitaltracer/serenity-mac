import AVFoundation
import Foundation
import Speech

// MARK: - Settings

enum VoiceTranscriptionModel: String, CaseIterable, Identifiable {
  case gpt4oTranscribe = "gpt-4o-transcribe"
  case gpt4oMiniTranscribe = "gpt-4o-mini-transcribe"
  case whisper = "whisper-1"

  var id: String { rawValue }

  /// OpenAI's list price per minute of audio.
  var usdPerMinute: Double {
    switch self {
    case .gpt4oTranscribe, .whisper: return 0.006
    case .gpt4oMiniTranscribe: return 0.003
    }
  }

  var detail: String {
    switch self {
    case .gpt4oTranscribe:
      return "Most accurate"
    case .gpt4oMiniTranscribe:
      return "Faster and cheaper for short captures"
    case .whisper:
      return "The original Whisper model"
    }
  }
}

/// What turns a recording into text: one saved key, or Apple's dictation on the device.
enum VoiceTranscriptionSource: Equatable {
  case key(id: String)
  case appleDictation

  private static let applePrefix = "apple"
  private static let keyPrefix = "key:"

  var storedValue: String {
    switch self {
    case .key(let id): return Self.keyPrefix + id
    case .appleDictation: return Self.applePrefix
    }
  }

  init?(storedValue: String?) {
    guard let storedValue else { return nil }
    if storedValue == Self.applePrefix {
      self = .appleDictation
    } else if storedValue.hasPrefix(Self.keyPrefix), storedValue.count > Self.keyPrefix.count {
      self = .key(id: String(storedValue.dropFirst(Self.keyPrefix.count)))
    } else {
      return nil
    }
  }

  /// Built-in OpenAI keys and Custom domain keys speak OpenAI's audio API.
  static func canTranscribe(_ credential: AICredentialEntity) -> Bool {
    credential.enabled && (credential.provider == .openai || credential.provider == .custom)
  }

  static func transcribingKeys(in credentials: [AICredentialEntity]) -> [AICredentialEntity] {
    credentials.filter(canTranscribe).sorted { lhs, rhs in
      lhs.priority == rhs.priority ? lhs.createdAt < rhs.createdAt : lhs.priority < rhs.priority
    }
  }

  /// A stored choice holds while its key is enabled. Otherwise the first enabled OpenAI key, else dictation:
  /// a Custom domain key is only ever picked by hand.
  static func resolve(stored: String?, credentials: [AICredentialEntity]) -> VoiceTranscriptionSource {
    let keys = transcribingKeys(in: credentials)
    switch VoiceTranscriptionSource(storedValue: stored) {
    case .appleDictation:
      return .appleDictation
    case .key(let id) where keys.contains(where: { $0.id == id }):
      return .key(id: id)
    default:
      return keys.first { $0.provider == .openai }.map { .key(id: $0.id) } ?? .appleDictation
    }
  }
}

/// The outcome of the last "Test" for one key and model; anything else reads as not tested.
enum VoiceKeyTestStatus: Equatable {
  case notTested
  case testing
  case ready
  case failed(String)
}

enum VoiceTranscriptionSettings {
  static let modelKey = "serenity.voice.transcriptionModel"
  static let vocabularyKey = "serenity.voice.vocabulary"
  static let sourceKey = "serenity.voice.transcriptionSource"
  static let keyTestsKey = "serenity.voice.keyTests"

  static var storedSource: String? {
    get { UserDefaults.standard.string(forKey: sourceKey) }
    set { UserDefaults.standard.set(newValue, forKey: sourceKey) }
  }

  /// Empty string means the test passed; anything else is the failure reason.
  static func testStatus(credentialID: String, model: VoiceTranscriptionModel) -> VoiceKeyTestStatus {
    let results = UserDefaults.standard.dictionary(forKey: keyTestsKey) as? [String: String] ?? [:]
    guard let result = results[testKey(credentialID, model)] else { return .notTested }
    return result.isEmpty ? .ready : .failed(result)
  }

  static func recordTest(credentialID: String, model: VoiceTranscriptionModel, failure: String?) {
    var results = UserDefaults.standard.dictionary(forKey: keyTestsKey) as? [String: String] ?? [:]
    results[testKey(credentialID, model)] = failure ?? ""
    UserDefaults.standard.set(results, forKey: keyTestsKey)
  }

  private static func testKey(_ credentialID: String, _ model: VoiceTranscriptionModel) -> String {
    "\(credentialID)|\(model.rawValue)"
  }

  static var model: VoiceTranscriptionModel {
    get { UserDefaults.standard.string(forKey: modelKey).flatMap(VoiceTranscriptionModel.init(rawValue:)) ?? .gpt4oTranscribe }
    set { UserDefaults.standard.set(newValue.rawValue, forKey: modelKey) }
  }

  /// Names and jargon passed to the model as a prompt, so "CloudKit" does not come back as "cloud kit".
  static var vocabulary: String {
    get { UserDefaults.standard.string(forKey: vocabularyKey) ?? "" }
    set { UserDefaults.standard.set(newValue, forKey: vocabularyKey) }
  }
}

// MARK: - Transcription

enum VoiceTranscriptionError: Error, LocalizedError, Equatable {
  case noOpenAIKey
  case emptyRecording
  case nothingHeard

  var errorDescription: String? {
    switch self {
    case .noOpenAIKey:
      return "Voice capture uses OpenAI for transcription. Add an OpenAI key in Settings > AI Provider."
    case .emptyRecording:
      return "The recording was empty."
    case .nothingHeard:
      return "No speech was picked up. Try again a little closer to the microphone."
    }
  }
}

struct VoiceTranscriptionResult: Equatable {
  var text: String
  var inputTokens = 0
  var outputTokens = 0
  /// Audio length the provider billed, when it said so.
  var billedSeconds: Double?
}

enum VoiceTranscriptionClient {
  static let endpoint = URL(string: "https://api.openai.com/v1/audio/transcriptions")!

  static func cost(model: VoiceTranscriptionModel, seconds: Double?) -> Double? {
    guard let seconds, seconds > 0 else { return nil }
    return seconds / 60 * model.usdPerMinute
  }

  /// A Custom domain key posts to `/v1/audio/transcriptions` under its own domain.
  static func url(for endpoint: AIProviderEndpoint) throws -> URL {
    endpoint.provider == .custom ? try endpoint.customURL(path: "/audio/transcriptions") : self.endpoint
  }

  static func transcribe(
    fileURL: URL,
    apiKey: String,
    model: VoiceTranscriptionModel,
    vocabulary: String,
    url: URL = endpoint
  ) async throws -> VoiceTranscriptionResult {
    let audio = try Data(contentsOf: fileURL)
    return try await transcribe(
      audio: audio,
      fileName: fileURL.lastPathComponent,
      contentType: "audio/mp4",
      apiKey: apiKey,
      model: model,
      vocabulary: vocabulary,
      url: url
    )
  }

  static func transcribe(
    audio: Data,
    fileName: String,
    contentType: String,
    apiKey: String,
    model: VoiceTranscriptionModel,
    vocabulary: String,
    url: URL
  ) async throws -> VoiceTranscriptionResult {
    guard !audio.isEmpty else { throw VoiceTranscriptionError.emptyRecording }

    let boundary = "Serenity-\(UUID().uuidString)"
    var request = URLRequest(url: url)
    request.httpMethod = "POST"
    request.timeoutInterval = 120
    request.setValue("Bearer \(apiKey)", forHTTPHeaderField: "Authorization")
    request.setValue("multipart/form-data; boundary=\(boundary)", forHTTPHeaderField: "Content-Type")
    request.httpBody = multipartBody(
      boundary: boundary,
      fields: ["model": model.rawValue, "response_format": "json", "prompt": vocabulary.trimmingCharacters(in: .whitespacesAndNewlines)],
      fileName: fileName,
      contentType: contentType,
      fileData: audio
    )

    let (data, response): (Data, URLResponse)
    do {
      (data, response) = try await URLSession.shared.data(for: request)
    } catch {
      throw AIProviderAPIError.network(error.localizedDescription)
    }
    guard let http = response as? HTTPURLResponse else { throw AIProviderAPIError.decoding }
    switch http.statusCode {
    case 200...299:
      break
    case 401:
      throw AIProviderAPIError.invalidKey
    case 403:
      throw AIProviderAPIError.permissionDenied(errorMessage(in: data))
    case 429:
      throw AIProviderAPIError.rateLimited
    default:
      throw AIProviderAPIError.unexpected(http.statusCode, errorMessage(in: data))
    }

    return try decodeResponse(data)
  }

  static func decodeResponse(_ data: Data) throws -> VoiceTranscriptionResult {
    struct Payload: Decodable {
      struct Usage: Decodable {
        let input_tokens: Int?
        let output_tokens: Int?
        let seconds: Double?
      }
      let text: String
      let usage: Usage?
    }
    guard let payload = try? JSONDecoder().decode(Payload.self, from: data) else {
      throw AIProviderAPIError.decoding
    }
    let text = payload.text.trimmingCharacters(in: .whitespacesAndNewlines)
    guard !text.isEmpty else { throw VoiceTranscriptionError.nothingHeard }
    return VoiceTranscriptionResult(
      text: text,
      inputTokens: payload.usage?.input_tokens ?? 0,
      outputTokens: payload.usage?.output_tokens ?? 0,
      billedSeconds: payload.usage?.seconds
    )
  }

  static func multipartBody(
    boundary: String,
    fields: [String: String],
    fileName: String,
    contentType: String = "audio/mp4",
    fileData: Data
  ) -> Data {
    var body = Data()
    func append(_ string: String) { body.append(Data(string.utf8)) }

    for (name, value) in fields.sorted(by: { $0.key < $1.key }) where !value.isEmpty {
      append("--\(boundary)\r\n")
      append("Content-Disposition: form-data; name=\"\(name)\"\r\n\r\n")
      append("\(value)\r\n")
    }
    append("--\(boundary)\r\n")
    append("Content-Disposition: form-data; name=\"file\"; filename=\"\(fileName)\"\r\n")
    append("Content-Type: \(contentType)\r\n\r\n")
    body.append(fileData)
    append("\r\n--\(boundary)--\r\n")
    return body
  }

  /// Half a second of 16 kHz mono silence as WAV, for a "Test" that costs a fraction of a cent.
  static func silentWAV(seconds: Double = 0.5, sampleRate: Int = 16_000) -> Data {
    let samples = Int(Double(sampleRate) * seconds)
    let dataSize = samples * 2
    var wav = Data()
    func append(_ string: String) { wav.append(Data(string.utf8)) }
    func append32(_ value: Int) { withUnsafeBytes(of: UInt32(value).littleEndian) { wav.append(contentsOf: $0) } }
    func append16(_ value: Int) { withUnsafeBytes(of: UInt16(value).littleEndian) { wav.append(contentsOf: $0) } }
    append("RIFF"); append32(36 + dataSize); append("WAVE")
    append("fmt "); append32(16); append16(1); append16(1); append32(sampleRate); append32(sampleRate * 2); append16(2); append16(16)
    append("data"); append32(dataSize)
    wav.append(Data(count: dataSize))
    return wav
  }

  private static func errorMessage(in data: Data) -> String? {
    guard let object = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
          let error = object["error"] as? [String: Any]
    else { return nil }
    return error["message"] as? String
  }
}

// MARK: - On-device fallback

/// Which engine turned the recording into text, so the review can say so.
enum VoiceTranscriptionEngine: Equatable {
  case openAI(VoiceTranscriptionModel)
  /// Apple's Speech framework; `onDevice` is false when this Mac or iPhone can only do it on Apple's servers.
  case apple(onDevice: Bool)

  var label: String {
    switch self {
    case .openAI(let model): return model.rawValue
    case .apple(let onDevice): return onDevice ? "On-device dictation" : "Apple dictation"
    }
  }
}

struct VoiceTranscript: Equatable {
  var text: String
  var engine: VoiceTranscriptionEngine
  /// Why OpenAI was not used, when it was skipped or failed.
  var fallbackReason: String?
}

enum AppleSpeechError: Error, LocalizedError, Equatable {
  case notAllowed
  case unavailable

  var errorDescription: String? {
    switch self {
    case .notAllowed:
      return "Serenity isn't allowed to use speech recognition. Allow it in System Settings > Privacy & Security > Speech Recognition, or add an OpenAI key in Settings > AI Provider."
    case .unavailable:
      return "Dictation isn't available for this language right now. Add an OpenAI key in Settings > AI Provider to transcribe with OpenAI."
    }
  }
}

enum VoiceTranscriptionFallback {
  /// OpenAI failures that dictation can stand in for. Nothing heard or an empty file would fail there too.
  static func shouldFallBack(after error: Error) -> Bool {
    switch error {
    case VoiceTranscriptionError.emptyRecording, VoiceTranscriptionError.nothingHeard:
      return false
    default:
      return true
    }
  }
}

enum AppleSpeechTranscriber {
  static func requestPermission() async -> Bool {
    switch SFSpeechRecognizer.authorizationStatus() {
    case .authorized:
      return true
    case .notDetermined:
      return await withCheckedContinuation { continuation in
        SFSpeechRecognizer.requestAuthorization { continuation.resume(returning: $0 == .authorized) }
      }
    default:
      return false
    }
  }

  static func transcribe(fileURL: URL, vocabulary: String) async throws -> (text: String, onDevice: Bool) {
    guard await requestPermission() else { throw AppleSpeechError.notAllowed }
    guard let recognizer = SFSpeechRecognizer(), recognizer.isAvailable else { throw AppleSpeechError.unavailable }

    let request = SFSpeechURLRecognitionRequest(url: fileURL)
    request.shouldReportPartialResults = false
    request.addsPunctuation = true
    let onDevice = recognizer.supportsOnDeviceRecognition
    request.requiresOnDeviceRecognition = onDevice
    request.contextualStrings = vocabulary
      .components(separatedBy: CharacterSet(charactersIn: ",\n"))
      .map { $0.trimmingCharacters(in: .whitespaces) }
      .filter { !$0.isEmpty }

    let text: String = try await withCheckedThrowingContinuation { continuation in
      var finished = false
      recognizer.recognitionTask(with: request) { result, error in
        guard !finished else { return }
        if let error {
          finished = true
          continuation.resume(throwing: error)
        } else if let result, result.isFinal {
          finished = true
          continuation.resume(returning: result.bestTranscription.formattedString)
        }
      }
    }
    withExtendedLifetime(recognizer) {}
    let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
    guard !trimmed.isEmpty else { throw VoiceTranscriptionError.nothingHeard }
    return (trimmed, onDevice)
  }
}

// MARK: - Splitting a recording into items

struct VoiceCaptureItem: Identifiable, Equatable {
  enum Kind: String, CaseIterable {
    case task
    case journal
    case goalCheckIn = "goal_check_in"
    case routineDone = "routine_done"
    case taskDone = "task_done"
  }

  var id = UUID().uuidString
  var kind: Kind
  var text: String
  var dueDate: Date?
  var hasTime = false
  var projectId: String?
  var goalId: String?
  var amount: Double?
  var routineId: String?
  /// The open task this finishes.
  var taskId: String?
  /// How long it takes, when that was said.
  var minutes: Int?
  /// Every day until its day. Nil when that was not said, false when it was turned off.
  var remindsDaily: Bool?
  var include = true
}

struct VoiceCaptureContext {
  struct Goal { let id: String; let title: String; let unit: String }
  struct Routine { let id: String; let title: String }
  struct Project { let id: String; let name: String }

  var goals: [Goal] = []
  var routines: [Routine] = []
  var projects: [Project] = []
  /// Matched on the device. The titles are not sent to the AI provider.
  var openTasks: [OpenTask] = []

  struct OpenTask { let id: String; let title: String }

  /// The open task that shares the most of its words with what was said.
  func openTask(named said: String) -> OpenTask? {
    func words(_ text: String) -> Set<String> { Set(text.lowercased().split { !$0.isLetter }.filter { $0.count > 3 }.map(String.init)) }
    let spoken = words(said)
    let scored = openTasks.map { task -> (OpenTask, Int, Double) in
      let own = words(task.title), shared = own.intersection(spoken).count
      return (task, shared, own.isEmpty ? 0 : Double(shared) / Double(own.count))
    }
    guard let best = scored.max(by: { ($0.1, $0.2) < ($1.1, $1.2) }), best.1 > 0 else { return nil }
    return best.0
  }
}

enum VoiceCaptureParser {
  static func schema() -> [String: Any] {
    [
      "title": "voice_capture_items",
      "type": "object",
      "additionalProperties": false,
      "required": ["items"],
      "properties": [
        "items": [
          "type": "array",
          "items": [
            "type": "object",
            "additionalProperties": false,
            "required": ["kind", "text", "due", "hasTime", "projectId", "goalId", "amount", "routineId", "remindDaily"],
            "properties": [
              "kind": ["type": "string", "enum": VoiceCaptureItem.Kind.allCases.map(\.rawValue)],
              "text": ["type": "string"],
              "due": ["type": ["string", "null"]],
              "hasTime": ["type": "boolean"],
              "projectId": ["type": ["string", "null"]],
              "goalId": ["type": ["string", "null"]],
              "amount": ["type": ["number", "null"]],
              "routineId": ["type": ["string", "null"]],
              "remindDaily": ["type": "boolean"],
            ],
          ],
        ],
      ],
    ]
  }

  static func systemPrompt() -> String {
    """
    You turn a spoken note into separate items for a personal productivity app. One note often holds \
    several things; return one item per thing, in the order they were said.

    Kinds:
    - task: something to do. "text" is a short imperative title. Set "due" when a day or time is said.
    - journal: a feeling, reflection or observation. "text" is the person's words, lightly cleaned up.
    - goal_check_in: progress already made toward one of the listed goals, such as "ran 5 km", \
    "log 5 k" or "read a book". Pick the goal whose unit matches what was said ("k" means km, "a" or \
    "one" means 1) and, when several share that unit, whose name fits. Set "goalId" to its id and \
    "amount" in the goal's unit. Put any remark in "text", or "" when there is none. Something still \
    to do, like "run 5 km tomorrow", is a task.
    - routine_done: the person did one of the listed routines today. Set "routineId" to a listed id.
    - task_done: the person says one particular thing they had to do is finished, such as "the \
    landlord reply is done" or "I sent the invoice". "text" names the thing in their words.

    Only use ids from the lists. When nothing listed fits, make it a task or a journal entry instead. \
    "due" is local time as yyyy-MM-dd or yyyy-MM-ddTHH:mm; set "hasTime" when a time of day was said. \
    A day of the month said without its month is the next one to come. \
    "projectId" is set only when the person names a listed project. Unused fields are null.

    Deadlines: "before the 12th" makes the 11th the last day, so "due" is the 11th. "by the 12th" and \
    "until the 12th" make "due" the 12th. "before 5 pm" is due at 5 pm.
    "remindDaily" is true when a task has to be done before a day that is still to come, or when the \
    person asks to be reminded to do it by a day, until a day or every day until then. It is false for \
    everything else, such as a task or reminder simply on a day, or a task due by a day with no \
    reminder asked for. When the person says what the task comes before, keep that in "text", such as \
    "Get a haircut before the event on the 12th".
    """
  }

  static func userPrompt(transcript: String, context: VoiceCaptureContext, now: Date, timeZone: TimeZone = .current) -> String {
    let formatter = DateFormatter()
    formatter.locale = Locale(identifier: "en_US_POSIX")
    formatter.timeZone = timeZone
    formatter.dateFormat = "EEEE yyyy-MM-dd HH:mm"

    func list(_ lines: [String]) -> String { lines.isEmpty ? "(none)" : lines.joined(separator: "\n") }

    return """
    Now: \(formatter.string(from: now)) (\(timeZone.identifier))

    Goals:
    \(list(context.goals.map { "- \($0.id): \($0.title)\($0.unit.isEmpty ? "" : " [\($0.unit)]")" }))

    Routines:
    \(list(context.routines.map { "- \($0.id): \($0.title)" }))

    Projects:
    \(list(context.projects.map { "- \($0.id): \($0.name)" }))

    Note:
    \(transcript)
    """
  }

  static func decode(_ text: String, context: VoiceCaptureContext, timeZone: TimeZone = .current) throws -> [VoiceCaptureItem] {
    struct Raw: Decodable {
      struct Item: Decodable {
        let kind: String
        let text: String
        let due: String?
        let hasTime: Bool?
        let projectId: String?
        let goalId: String?
        let amount: Double?
        let routineId: String?
        let remindDaily: Bool?
      }
      let items: [Item]
    }

    let start = text.firstIndex(of: "{") ?? text.startIndex
    let end = text.lastIndex(of: "}").map { text.index(after: $0) } ?? text.endIndex
    guard let data = String(text[start..<end]).data(using: .utf8) else { throw AIProviderAPIError.decoding }
    let raw = try JSONDecoder().decode(Raw.self, from: data)

    let goalIDs = Set(context.goals.map(\.id))
    let routineIDs = Set(context.routines.map(\.id))
    let projectIDs = Set(context.projects.map(\.id))

    return raw.items.compactMap { item in
      var kind = VoiceCaptureItem.Kind(rawValue: item.kind) ?? .task
      let words = item.text.trimmingCharacters(in: .whitespacesAndNewlines)
      // An id the model made up demotes the item rather than pointing it at nothing.
      if kind == .goalCheckIn, item.goalId.map(goalIDs.contains) != true { kind = .journal }
      if kind == .routineDone, item.routineId.map(routineIDs.contains) != true { kind = .task }
      let finishes = kind == .taskDone ? context.openTask(named: words) : nil
      if kind == .taskDone, finishes == nil { kind = .journal }
      if words.isEmpty, kind == .task || kind == .journal { return nil }
      let (title, minutes) = kind == .task ? TaskLength.read(words) : (words, nil)

      let due = item.due.flatMap { parseDue($0, timeZone: timeZone) }
      return VoiceCaptureItem(
        kind: kind,
        text: finishes?.title ?? title,
        dueDate: kind == .task ? due : nil,
        hasTime: kind == .task && due != nil && (item.hasTime ?? false),
        projectId: kind == .task ? item.projectId.flatMap { projectIDs.contains($0) ? $0 : nil } : nil,
        goalId: kind == .goalCheckIn ? item.goalId : nil,
        amount: kind == .goalCheckIn ? (item.amount ?? 1) : nil,
        routineId: kind == .routineDone ? item.routineId : nil,
        taskId: finishes?.id,
        minutes: minutes,
        remindsDaily: kind == .task && due != nil && item.remindDaily == true ? true : nil
      )
    }
  }

  static func parseDue(_ raw: String, timeZone: TimeZone = .current) -> Date? {
    let formatter = DateFormatter()
    formatter.locale = Locale(identifier: "en_US_POSIX")
    formatter.timeZone = timeZone
    for format in ["yyyy-MM-dd'T'HH:mm", "yyyy-MM-dd'T'HH:mm:ss", "yyyy-MM-dd"] {
      formatter.dateFormat = format
      if let date = formatter.date(from: raw.trimmingCharacters(in: .whitespaces)) { return date }
    }
    return nil
  }
}

// MARK: - Recording

@MainActor
final class VoiceRecorder: ObservableObject {
  static let maximumDuration: TimeInterval = 10 * 60
  static let levelCount = 48

  static func elapsedText(_ interval: TimeInterval) -> String {
    let seconds = Int(interval)
    return String(format: "%d:%02d", seconds / 60, seconds % 60)
  }

  @Published private(set) var levels: [Double] = Array(repeating: 0.04, count: levelCount)
  @Published private(set) var elapsed: TimeInterval = 0
  @Published private(set) var isRecording = false

  private var recorder: AVAudioRecorder?
  private var meterTimer: Timer?
  private var fileURL: URL?

  static func requestPermission() async -> Bool {
#if os(macOS)
    switch AVCaptureDevice.authorizationStatus(for: .audio) {
    case .authorized:
      return true
    case .notDetermined:
      return await AVCaptureDevice.requestAccess(for: .audio)
    default:
      return false
    }
#else
    return await AVAudioApplication.requestRecordPermission()
#endif
  }

  func start() throws {
#if os(iOS)
    let session = AVAudioSession.sharedInstance()
    // .spokenAudio is a playback mode: a real iPhone refuses it here with error -50, the simulator does not.
    try session.setCategory(.record, mode: .default)
    try session.setActive(true)
#endif
    let url = FileManager.default.temporaryDirectory.appendingPathComponent("serenity-voice-\(UUID().uuidString).m4a")
    let recorder = try AVAudioRecorder(
      url: url,
      settings: [
        AVFormatIDKey: kAudioFormatMPEG4AAC,
        AVSampleRateKey: 16_000,
        AVNumberOfChannelsKey: 1,
        AVEncoderAudioQualityKey: AVAudioQuality.medium.rawValue,
      ]
    )
    recorder.isMeteringEnabled = true
    guard recorder.record(forDuration: Self.maximumDuration) else {
      throw VoiceTranscriptionError.emptyRecording
    }

    self.recorder = recorder
    fileURL = url
    elapsed = 0
    levels = Array(repeating: 0.04, count: Self.levelCount)
    isRecording = true
    meterTimer = Timer.scheduledTimer(withTimeInterval: 0.08, repeats: true) { [weak self] _ in
      Task { @MainActor in self?.sampleLevel() }
    }
  }

  /// Ends the recording and hands back the file. The caller deletes it once transcribed.
  func stop() -> URL? {
    guard let recorder else { return nil }
    recorder.stop()
    finishSession()
    return fileURL
  }

  func cancel() {
    recorder?.stop()
    if let fileURL { try? FileManager.default.removeItem(at: fileURL) }
    finishSession()
  }

  private func finishSession() {
    meterTimer?.invalidate()
    meterTimer = nil
    recorder = nil
    isRecording = false
#if os(iOS)
    try? AVAudioSession.sharedInstance().setActive(false, options: .notifyOthersOnDeactivation)
#endif
  }

  private func sampleLevel() {
    guard let recorder, recorder.isRecording else {
      if isRecording { _ = stop() }
      return
    }
    recorder.updateMeters()
    let power = Double(recorder.averagePower(forChannel: 0))
    // -50 dB and below reads as silence; the curve keeps quiet speech visible.
    let level = max(0.04, min(1, pow(10, power / 40)))
    levels = Array(levels.dropFirst()) + [level]
    elapsed = recorder.currentTime
  }
}

// MARK: - Goal check-ins without a model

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

/// Finds "ran 5 km", "log 5 k" or "read a book" in a transcript and ties each to a hand-logged goal
/// by unit, using the goal's name to choose between goals that share one.
enum VoiceGoalMatcher {
  struct Match: Equatable {
    let goalId: String
    let amount: Double
    let clause: String
  }

  private static let unitAliases: [Set<String>] = [
    ["k", "km", "kms", "kilometer", "kilometers", "kilometre", "kilometres", "klick", "klicks"],
    ["mi", "mile", "miles"],
    ["min", "mins", "minute", "minutes"],
    ["h", "hr", "hrs", "hour", "hours"],
    ["page", "pages", "pg", "pgs"],
    ["book", "books", "novel", "novels"],
    ["step", "steps"],
    ["rep", "reps", "repetition", "repetitions"],
  ]

  private static let numberWords: [String: Double] = [
    "a": 1, "an": 1, "one": 1, "two": 2, "three": 3, "four": 4, "five": 5, "six": 6, "seven": 7,
    "eight": 8, "nine": 9, "ten": 10, "eleven": 11, "twelve": 12, "fifteen": 15, "twenty": 20,
    "thirty": 30, "forty": 40, "fifty": 50, "sixty": 60, "hundred": 100, "half": 0.5,
  ]

  private static let irregular: [String: String] = [
    "ran": "run", "running": "run", "runs": "run", "read": "read", "reading": "read", "wrote": "write",
    "written": "write", "writing": "write", "swam": "swim", "swimming": "swim", "rode": "ride",
    "riding": "ride", "did": "do", "done": "do", "went": "go", "meditated": "meditate",
  ]

  /// Words that make a clause a plan rather than something already done.
  private static let planMarkers: Set<String> = [
    "tomorrow", "tonight", "next", "later", "need", "needs", "should", "must", "remind", "want", "will", "going", "plan",
  ]

  private static let stopwords: Set<String> = [
    "a", "an", "the", "of", "to", "in", "on", "for", "per", "by", "and", "my", "i", "this", "month", "week",
    "year", "day", "daily", "weekly", "monthly", "every", "each",
  ]

  static func matches(in transcript: String, goals: [VoiceCaptureContext.Goal]) -> [Match] {
    let withUnits = goals.filter { !$0.unit.trimmingCharacters(in: .whitespaces).isEmpty }
    guard !withUnits.isEmpty else { return [] }
    return clauses(of: transcript).compactMap { match(clause: $0, goals: withUnits) }
  }

  /// Check-ins for what matched, and the rest of the note as one task, for when no model can split it.
  static func split(_ transcript: String, goals: [VoiceCaptureContext.Goal]) -> [VoiceCaptureItem] {
    let found = matches(in: transcript, goals: goals)
    var items = found.map { VoiceCaptureItem(kind: .goalCheckIn, text: "", goalId: $0.goalId, amount: $0.amount) }
    let matched = Set(found.map(\.clause))
    let rest = clauses(of: transcript).filter { !matched.contains($0) }.joined(separator: ", ")
    if found.isEmpty {
      items.append(VoiceCaptureItem(kind: .task, text: transcript.trimmingCharacters(in: .whitespacesAndNewlines)))
    } else if !rest.isEmpty {
      items.append(VoiceCaptureItem(kind: .task, text: rest.prefix(1).uppercased() + rest.dropFirst()))
    }
    return items
  }

  static func clauses(of text: String) -> [String] {
    let lowered = text.lowercased()
    let separators = CharacterSet(charactersIn: ".,;!?\n")
    return lowered.components(separatedBy: separators)
      .flatMap { $0.components(separatedBy: " and ") }
      .flatMap { $0.components(separatedBy: " then ") }
      .map { $0.trimmingCharacters(in: .whitespaces) }
      .filter { !$0.isEmpty }
  }

  private static func match(clause: String, goals: [VoiceCaptureContext.Goal]) -> Match? {
    let words = tokens(clause)
    guard !words.contains(where: planMarkers.contains) else { return nil }

    for (index, word) in words.enumerated() {
      guard let amount = amount(word) else { continue }
      // "5k" arrives as one word; "5 k" as two.
      let attached = word.first?.isNumber == true ? word.drop { $0.isNumber || $0 == "." } : ""
      let unitWord = attached.isEmpty ? (index + 1 < words.count ? words[index + 1] : "") : String(attached)
      let candidates = goals.filter { forms(of: $0.unit).contains(unitWord) }
      guard !candidates.isEmpty else { continue }

      let stems = words.map(stem)
      let scored = candidates.map { goal in
        (goal, nameWords(goal).filter { name in stems.contains { fits($0, name) } }.count)
      }
      let best = scored.map(\.1).max() ?? 0
      let winners = scored.filter { $0.1 == best }
      guard winners.count == 1 || candidates.count == 1 else { continue }
      return Match(goalId: winners[0].0.id, amount: amount, clause: clause)
    }
    return nil
  }

  private static func tokens(_ text: String) -> [String] {
    text.split { !$0.isLetter && !$0.isNumber && $0 != "." }
      .map { String($0).trimmingCharacters(in: CharacterSet(charactersIn: ".")) }
      .filter { !$0.isEmpty }
  }

  private static func amount(_ word: String) -> Double? {
    if let value = numberWords[word] { return value }
    let digits = word.prefix { $0.isNumber || $0 == "." }
    guard !digits.isEmpty, let value = Double(digits), value > 0 else { return nil }
    return value
  }

  private static func forms(of unit: String) -> Set<String> {
    let base = unit.lowercased().trimmingCharacters(in: .whitespaces)
    let singular = GoalReport.singular(base)
    var forms: Set<String> = [base, singular, singular + "s"]
    for group in unitAliases where !group.isDisjoint(with: forms) { forms.formUnion(group) }
    return forms
  }

  private static func nameWords(_ goal: VoiceCaptureContext.Goal) -> Set<String> {
    let unitForms = forms(of: goal.unit)
    return Set(tokens(goal.title.lowercased())
      .filter { !stopwords.contains($0) && !unitForms.contains($0) && amount($0) == nil }
      .map(stem))
  }

  /// "cycl" from "cycled" fits "cycle".
  private static func fits(_ lhs: String, _ rhs: String) -> Bool {
    if lhs == rhs { return true }
    let (short, long) = lhs.count <= rhs.count ? (lhs, rhs) : (rhs, lhs)
    return short.count >= 4 && long.hasPrefix(short)
  }

  private static func stem(_ word: String) -> String {
    if let base = irregular[word] { return base }
    for suffix in ["ing", "ed", "s"] where word.hasSuffix(suffix) && word.count > suffix.count + 2 {
      return String(word.dropLast(suffix.count))
    }
    return word
  }
}
