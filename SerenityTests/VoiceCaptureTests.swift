import Foundation
import XCTest
@testable import SerenityMac

final class VoiceCaptureParserTests: XCTestCase {
  private let utc = TimeZone(identifier: "UTC")!
  private let context = VoiceCaptureContext(
    goals: [.init(id: "run", title: "Run 60 km a month", unit: "km")],
    routines: [.init(id: "walk", title: "Evening walk")],
    projects: [.init(id: "agency", name: "Agency")]
  )

  func testSayingATaskIsDoneFindsItOnTheDeviceAndSendsNoTitles() throws {
    let context = VoiceCaptureContext(openTasks: [.init(id: "a", title: "Reply to the landlord"), .init(id: "b", title: "Reply to Priya about the offsite")])
    let reply = """
    {"items":[{"kind":"task_done","text":"the landlord reply","due":null,"hasTime":false,"projectId":null,"goalId":null,"amount":null,"routineId":null},
    {"kind":"task_done","text":"the garden fence","due":null,"hasTime":false,"projectId":null,"goalId":null,"amount":null,"routineId":null},
    {"kind":"task","text":"Draft the plan for 90 minutes","due":null,"hasTime":false,"projectId":null,"goalId":null,"amount":null,"routineId":null}]}
    """
    let items = try VoiceCaptureParser.decode(reply, context: context)
    XCTAssertEqual(items.map(\.kind), [.taskDone, .journal, .task])
    XCTAssertEqual(items[0].taskId, "a")
    XCTAssertEqual(items[0].text, "Reply to the landlord")
    XCTAssertEqual(items[2].text, "Draft the plan")
    XCTAssertEqual(items[2].minutes, 90)
    XCTAssertFalse(VoiceCaptureParser.userPrompt(transcript: "hello", context: context, now: Date()).contains("landlord"))
  }

  func testADeadlineRemindsDailyOnlyWithADay() throws {
    func item(_ due: String, _ daily: String) -> String { #"{"kind":"task","text":"Get a haircut before the event","due":\#(due),"hasTime":false,"projectId":null,"goalId":null,"amount":null,"routineId":null\#(daily)}"# }
    let reply = "{\"items\":[\(item("\"2027-01-11\"", ",\"remindDaily\":true")),\(item("null", ",\"remindDaily\":true")),\(item("\"2027-01-11\"", ""))]}"
    XCTAssertEqual(try VoiceCaptureParser.decode(reply, context: context).map(\.remindsDaily), [true, nil, nil])
  }

  func testSplitsOneNoteIntoTypedItems() throws {
    let response = """
    {"items":[
      {"kind":"task","text":"Send the Acme invoice","due":"2026-11-13T15:00","hasTime":true,"projectId":"agency","goalId":null,"amount":null,"routineId":null},
      {"kind":"goal_check_in","text":"felt slow","due":null,"hasTime":false,"projectId":null,"goalId":"run","amount":5,"routineId":null},
      {"kind":"journal","text":"Felt scattered first thing.","due":null,"hasTime":false,"projectId":null,"goalId":null,"amount":null,"routineId":null},
      {"kind":"routine_done","text":"","due":null,"hasTime":false,"projectId":null,"goalId":null,"amount":null,"routineId":"walk"}
    ]}
    """

    let items = try VoiceCaptureParser.decode(response, context: context, timeZone: utc)

    XCTAssertEqual(items.map(\.kind), [.task, .goalCheckIn, .journal, .routineDone])
    XCTAssertEqual(items[0].projectId, "agency")
    XCTAssertTrue(items[0].hasTime)
    XCTAssertEqual(items[0].dueDate, ISO8601DateFormatter().date(from: "2026-11-13T15:00:00Z"))
    XCTAssertEqual(items[1].amount, 5)
    XCTAssertEqual(items[3].routineId, "walk")
  }

  func testMadeUpIdsDemoteTheItem() throws {
    let response = """
    {"items":[
      {"kind":"goal_check_in","text":"did 20 pushups","due":null,"hasTime":false,"projectId":null,"goalId":"invented","amount":20,"routineId":null},
      {"kind":"routine_done","text":"meditated","due":null,"hasTime":false,"projectId":null,"goalId":null,"amount":null,"routineId":"nope"},
      {"kind":"task","text":"Call Sam","due":"tomorrow","hasTime":false,"projectId":"ghost","goalId":null,"amount":null,"routineId":null}
    ]}
    """

    let items = try VoiceCaptureParser.decode(response, context: context, timeZone: utc)

    XCTAssertEqual(items.map(\.kind), [.journal, .task, .task])
    XCTAssertNil(items[0].goalId)
    XCTAssertNil(items[2].projectId)
    XCTAssertNil(items[2].dueDate, "an unparseable date is dropped rather than guessed")
  }

  func testPromptListsWhatTheModelMayReference() {
    let prompt = VoiceCaptureParser.userPrompt(
      transcript: "Ran five k",
      context: context,
      now: Date(timeIntervalSince1970: 1_794_384_000),
      timeZone: utc
    )

    XCTAssertTrue(prompt.contains("- run: Run 60 km a month [km]"))
    XCTAssertTrue(prompt.contains("- walk: Evening walk"))
    XCTAssertTrue(prompt.contains("Ran five k"))
  }

  func testUploadCarriesModelPromptAndAudio() {
    let body = VoiceTranscriptionClient.multipartBody(
      boundary: "B",
      fields: ["model": "gpt-4o-transcribe", "prompt": "CloudKit", "response_format": "json"],
      fileName: "note.m4a",
      fileData: Data("audio".utf8)
    )
    let text = String(decoding: body, as: UTF8.self)

    XCTAssertTrue(text.contains("name=\"model\"\r\n\r\ngpt-4o-transcribe\r\n"))
    XCTAssertTrue(text.contains("name=\"prompt\"\r\n\r\nCloudKit\r\n"))
    XCTAssertTrue(text.contains("filename=\"note.m4a\"\r\nContent-Type: audio/mp4\r\n\r\naudio\r\n"))
    XCTAssertTrue(text.hasSuffix("--B--\r\n"))
  }

  func testTranscriptionResponseCarriesBilledUsage() throws {
    let whisper = try VoiceTranscriptionClient.decodeResponse(
      Data(#"{"text":" Buy milk ","usage":{"type":"duration","seconds":42}}"#.utf8)
    )
    XCTAssertEqual(whisper.text, "Buy milk")
    XCTAssertEqual(whisper.billedSeconds, 42)

    let tokens = try VoiceTranscriptionClient.decodeResponse(
      Data(#"{"text":"Buy milk","usage":{"type":"tokens","input_tokens":120,"output_tokens":8,"total_tokens":128}}"#.utf8)
    )
    XCTAssertEqual(tokens.inputTokens, 120)
    XCTAssertEqual(tokens.outputTokens, 8)
    XCTAssertNil(tokens.billedSeconds)
  }

  func testDictationStandsInForOpenAIUnlessNothingWasSaid() {
    XCTAssertTrue(VoiceTranscriptionFallback.shouldFallBack(after: AIProviderAPIError.network("offline")))
    XCTAssertTrue(VoiceTranscriptionFallback.shouldFallBack(after: AIProviderAPIError.invalidKey))
    XCTAssertTrue(VoiceTranscriptionFallback.shouldFallBack(after: AIProviderAPIError.unexpected(503, nil)))
    XCTAssertFalse(VoiceTranscriptionFallback.shouldFallBack(after: VoiceTranscriptionError.nothingHeard))
    XCTAssertFalse(VoiceTranscriptionFallback.shouldFallBack(after: VoiceTranscriptionError.emptyRecording))
  }

  func testTheEngineIsNamedInTheSheet() {
    XCTAssertEqual(VoiceTranscriptionEngine.openAI(.gpt4oMiniTranscribe).label, "gpt-4o-mini-transcribe")
    XCTAssertEqual(VoiceTranscriptionEngine.apple(onDevice: true).label, "On-device dictation")
    XCTAssertEqual(VoiceTranscriptionEngine.apple(onDevice: false).label, "Apple dictation")
  }

  func testTranscriptionCostFollowsAudioLength() {
    XCTAssertEqual(VoiceTranscriptionClient.cost(model: .gpt4oTranscribe, seconds: 90)!, 0.009, accuracy: 1e-9)
    XCTAssertEqual(VoiceTranscriptionClient.cost(model: .gpt4oMiniTranscribe, seconds: 60)!, 0.003, accuracy: 1e-9)
    XCTAssertNil(VoiceTranscriptionClient.cost(model: .whisper, seconds: nil))
  }
}

final class VoiceGoalMatcherTests: XCTestCase {
  private let goals: [VoiceCaptureContext.Goal] = [
    .init(id: "run", title: "Run 60 km a month", unit: "km"),
    .init(id: "ride", title: "Cycle 200 km", unit: "km"),
    .init(id: "books", title: "Read 12 books", unit: "books"),
    .init(id: "pages", title: "Read 300 pages", unit: "pages"),
  ]

  func testDistanceGoesToTheGoalWhoseNameFits() {
    XCTAssertEqual(VoiceGoalMatcher.matches(in: "Ran 5 km this morning", goals: goals).map(\.goalId), ["run"])
    XCTAssertEqual(VoiceGoalMatcher.matches(in: "cycled 20 kilometres", goals: goals).map(\.goalId), ["ride"])
  }

  func testShortUnitsAndWordNumbersCount() {
    let single = [VoiceCaptureContext.Goal(id: "run", title: "Run 60 km a month", unit: "km")]
    XCTAssertEqual(VoiceGoalMatcher.matches(in: "log 5 k", goals: single).first?.amount, 5)
    XCTAssertEqual(VoiceGoalMatcher.matches(in: "log 5k", goals: single).first?.amount, 5)
    XCTAssertEqual(VoiceGoalMatcher.matches(in: "read a book", goals: goals).first, .init(goalId: "books", amount: 1, clause: "read a book"))
    XCTAssertEqual(VoiceGoalMatcher.matches(in: "read twenty pages", goals: goals).first?.goalId, "pages")
  }

  func testAmbiguousUnitsAndPlansAreLeftAlone() {
    XCTAssertTrue(VoiceGoalMatcher.matches(in: "did 5 km", goals: goals).isEmpty, "two km goals and no name to choose by")
    XCTAssertTrue(VoiceGoalMatcher.matches(in: "run 5 km tomorrow", goals: goals).isEmpty)
    XCTAssertTrue(VoiceGoalMatcher.matches(in: "call the bank", goals: goals).isEmpty)
  }

  func testSplitKeepsTheRestAsOneTask() {
    let items = VoiceGoalMatcher.split("Ran 5 km and email Priya about the invoice", goals: goals)
    XCTAssertEqual(items.map(\.kind), [.goalCheckIn, .task])
    XCTAssertEqual(items[0].goalId, "run")
    XCTAssertEqual(items[0].amount, 5)
    XCTAssertEqual(items[1].text, "Email priya about the invoice")

    let plain = VoiceGoalMatcher.split("Email Priya", goals: goals)
    XCTAssertEqual(plain.map(\.kind), [.task])
    XCTAssertEqual(plain.first?.text, "Email Priya")
  }

  func testACheckInWithoutAnAmountCountsAsOne() throws {
    let response = #"{"items":[{"kind":"goal_check_in","text":"","due":null,"hasTime":false,"projectId":null,"goalId":"books","amount":null,"routineId":null}]}"#
    let items = try VoiceCaptureParser.decode(response, context: VoiceCaptureContext(goals: goals))
    XCTAssertEqual(items.first?.kind, .goalCheckIn)
    XCTAssertEqual(items.first?.amount, 1)
  }
}

@MainActor
final class VoiceCaptureSavingTests: XCTestCase {
  func testSavesEachKindWhereItBelongs() async throws {
    let baseURL = URL(fileURLWithPath: NSTemporaryDirectory(), isDirectory: true)
      .appendingPathComponent("serenity-voice-state-\(UUID().uuidString)", isDirectory: true)
    try FileManager.default.createDirectory(at: baseURL, withIntermediateDirectories: true)
    let suiteName = "serenity.voice.\(UUID().uuidString)"
    let defaults = UserDefaults(suiteName: suiteName)!
    defer {
      defaults.removePersistentDomain(forName: suiteName)
      try? FileManager.default.removeItem(at: baseURL)
    }
    let state = AppState(
      backendProfileManager: BackendProfileManager(
        defaults: defaults,
        defaultsKey: "voice.backend",
        registry: BackendProfileRegistry(
          descriptors: BackendProfileRegistry.live.descriptors,
          validators: [.sqliteLocal: { .available(message: "ok") }]
        )
      ),
      sqliteBackendAdapter: SQLiteBackendAdapter(databaseURL: baseURL.appendingPathComponent("serenity.sqlite")),
      serenityCloudAdapter: nil,
      externalPostgresAdapter: nil
    )

    var draft = GoalDraft()
    draft.title = "Run"
    draft.kind = .target
    draft.target = 60
    draft.unit = "km"
    await state.createGoal(draft)
    await state.createRoutine(title: "Walk", schedule: .daily, timeOfDay: .evening)
    let goalID = try XCTUnwrap(state.goals.first?.id)
    let routineID = try XCTUnwrap(state.routines.first?.id)

    let saved = await state.saveVoiceCaptureItems([
      VoiceCaptureItem(kind: .task, text: "Send the invoice", dueDate: Date(), hasTime: false),
      VoiceCaptureItem(kind: .journal, text: "Felt scattered."),
      VoiceCaptureItem(kind: .goalCheckIn, text: "felt slow", goalId: goalID, amount: 5),
      VoiceCaptureItem(kind: .routineDone, text: "", routineId: routineID),
      VoiceCaptureItem(kind: .task, text: "Left out", include: false),
    ])

    XCTAssertNil(state.activeAlert?.message)
    XCTAssertEqual(saved, 4)
    XCTAssertEqual(state.tasks.map(\.title), ["Send the invoice"])
    XCTAssertEqual(state.tasks.first?.tags, ["voice"])
    XCTAssertEqual(state.tasks.first?.dueDate, Calendar.current.startOfDay(for: Date()))
    XCTAssertEqual(state.journalEntries.map(\.content), ["Felt scattered."])
    XCTAssertEqual(state.goals.first?.config.checkIns?.map(\.amount), [5])
    XCTAssertEqual(state.routineSummaries().first?.today, .done)

    var focus = GoalDraft()
    focus.title = "Deep work"
    focus.kind = .target
    focus.source = .focusTime
    focus.target = 10
    await state.createGoal(focus)
    XCTAssertEqual(state.voiceCaptureContext.goals.map(\.title), ["Run"], "only hand-logged goals take voice check-ins")
  }
}

final class VoiceTranscriptionSourceTests: XCTestCase {
  private func key(
    _ id: String,
    _ provider: AICredentialProvider,
    enabled: Bool = true,
    priority: Int = 0,
    baseURL: String? = nil
  ) -> AICredentialEntity {
    AICredentialEntity(
      id: id,
      provider: provider,
      name: id,
      apiKeyEncrypted: "keychain://\(id)",
      modelPreference: nil,
      enabled: enabled,
      priority: priority,
      metadataJSON: baseURL.map { "{\"baseURL\":\"\($0)\"}" } ?? "{}",
      lastUsedAt: nil,
      totalRequests: 0,
      totalTokens: 0,
      successCount: 0,
      errorCount: 0,
      lastError: nil,
      lastErrorAt: nil,
      createdAt: Date(timeIntervalSince1970: 0),
      updatedAt: Date(timeIntervalSince1970: 0)
    )
  }

  func testNothingStoredPicksAnEnabledOpenAIKeyAndNeverACustomOne() {
    let custom = key("mine", .custom, priority: 0)
    let openAI = key("oai", .openai, priority: 1)
    XCTAssertEqual(VoiceTranscriptionSource.resolve(stored: nil, credentials: [custom, openAI]), .key(id: "oai"))
    XCTAssertEqual(VoiceTranscriptionSource.resolve(stored: nil, credentials: [custom]), .appleDictation)
    XCTAssertEqual(VoiceTranscriptionSource.resolve(stored: "", credentials: [key("off", .openai, enabled: false)]), .appleDictation)
  }

  func testAChosenCustomKeyHoldsWhileEnabled() {
    let keys = [key("oai", .openai), key("mine", .custom)]
    XCTAssertEqual(VoiceTranscriptionSource.resolve(stored: "key:mine", credentials: keys), .key(id: "mine"))
    XCTAssertEqual(VoiceTranscriptionSource.resolve(stored: "apple", credentials: keys), .appleDictation)
  }

  func testADisabledOrDeletedChoiceFallsBackToTheDefault() {
    let disabled = [key("oai", .openai), key("mine", .custom, enabled: false)]
    XCTAssertEqual(VoiceTranscriptionSource.resolve(stored: "key:mine", credentials: disabled), .key(id: "oai"))
    XCTAssertEqual(VoiceTranscriptionSource.resolve(stored: "key:gone", credentials: [key("mine", .custom)]), .appleDictation)
  }

  func testOnlyOpenAIAndCustomKeysCanTranscribe() {
    let keys = [key("a", .anthropic), key("g", .gemini), key("o", .openai, priority: 2), key("c", .custom, priority: 1)]
    XCTAssertEqual(VoiceTranscriptionSource.transcribingKeys(in: keys).map(\.id), ["c", "o"])
    XCTAssertEqual(VoiceTranscriptionSource.resolve(stored: "key:a", credentials: keys), .key(id: "o"))
  }

  func testStoredValueRoundTrips() {
    for source in [VoiceTranscriptionSource.appleDictation, .key(id: "abc")] {
      XCTAssertEqual(VoiceTranscriptionSource(storedValue: source.storedValue), source)
    }
    XCTAssertNil(VoiceTranscriptionSource(storedValue: "key:"))
  }

  func testCustomKeysPostToTheirOwnDomain() throws {
    let custom = AIProviderEndpoint(provider: .custom, baseURL: "example.com/llm/")
    XCTAssertEqual(try VoiceTranscriptionClient.url(for: custom).absoluteString, "https://example.com/llm/v1/audio/transcriptions")
    XCTAssertEqual(try VoiceTranscriptionClient.url(for: AIProviderEndpoint(provider: .openai)), VoiceTranscriptionClient.endpoint)
  }

  func testTheTestClipIsAShortValidWAV() {
    let wav = VoiceTranscriptionClient.silentWAV()
    XCTAssertEqual(String(decoding: wav.prefix(4), as: UTF8.self), "RIFF")
    XCTAssertEqual(String(decoding: wav[8..<12], as: UTF8.self), "WAVE")
    XCTAssertEqual(wav.count, 44 + 16_000)
  }
}
