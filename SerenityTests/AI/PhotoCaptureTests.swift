import AppKit
import XCTest
@testable import SerenityMac

final class PhotoCaptureTests: XCTestCase {
  private let photo = Data("jpeg-bytes".utf8)
  private var encoded: String { photo.base64EncodedString() }

  override func setUp() {
    super.setUp()
    URLProtocol.registerClass(ProviderStubProtocol.self)
  }

  override func tearDown() {
    URLProtocol.unregisterClass(ProviderStubProtocol.self)
    ProviderStubProtocol.reset()
    super.tearDown()
  }

  // MARK: - What each provider is sent

  func testAnthropicGetsTheImageAheadOfThePrompt() async throws {
    ProviderStubProtocol.reply = AIProviderRequestTests.anthropicReply(text: "{}")
    let parts = try await sentParts(.anthropic, at: "messages")

    let source = try XCTUnwrap(parts.first?["source"] as? [String: Any])
    XCTAssertEqual(parts.first?["type"] as? String, "image")
    XCTAssertEqual(source["media_type"] as? String, "image/jpeg")
    XCTAssertEqual(source["data"] as? String, encoded)
    XCTAssertEqual(parts.last?["type"] as? String, "text")
  }

  func testOpenAIGetsAnInputImage() async throws {
    ProviderStubProtocol.reply = Data(#"{"output_text": "{}"}"#.utf8)
    let parts = try await sentParts(.openai, at: "input")

    XCTAssertEqual(parts.first?["type"] as? String, "input_image")
    XCTAssertEqual(parts.first?["image_url"] as? String, "data:image/jpeg;base64,\(encoded)")
    XCTAssertEqual(parts.last?["type"] as? String, "input_text")
  }

  func testGeminiGetsInlineData() async throws {
    ProviderStubProtocol.reply = Data(#"{"candidates": [{"content": {"parts": [{"text": "{}"}]}}]}"#.utf8)
    try await send(.gemini)

    let contents = try XCTUnwrap(ProviderStubProtocol.lastBody?["contents"] as? [[String: Any]])
    let parts = try XCTUnwrap(contents.last?["parts"] as? [[String: Any]])
    XCTAssertEqual((parts.first?["inlineData"] as? [String: Any])?["data"] as? String, encoded)
    XCTAssertNotNil(parts.last?["text"])
  }

  func testChatCompletionProvidersGetAnImageURL() async throws {
    for provider in [AICredentialProvider.nvidia, .custom] {
      ProviderStubProtocol.reply = Data(#"{"choices": [{"message": {"content": "{}"}}]}"#.utf8)
      let parts = try await sentParts(provider, at: "messages")

      let url = (parts.first?["image_url"] as? [String: Any])?["url"] as? String
      XCTAssertEqual(url, "data:image/jpeg;base64,\(encoded)", provider.rawValue)
      XCTAssertEqual(parts.last?["type"] as? String, "text", provider.rawValue)
    }
  }

  func testWithoutPhotosTheMessageStaysAPlainString() async throws {
    ProviderStubProtocol.reply = Data(#"{"choices": [{"message": {"content": "{}"}}]}"#.utf8)
    try await send(.nvidia, images: [])

    let messages = try XCTUnwrap(ProviderStubProtocol.lastBody?["messages"] as? [[String: Any]])
    XCTAssertTrue(messages.last?["content"] is String)
  }

  // MARK: - Reading tasks

  func testTheMessageAndPhotoComeBackAsTasks() async throws {
    let json = #"{"tasks": [{"title": "Fix signup email", "due": "2026-12-23", "hasTime": false, "projectId": "p1"}, {"title": "Book demo room", "due": "2026-12-23", "hasTime": false, "projectId": "made-up"}, {"title": " ", "due": null, "hasTime": false, "projectId": null}]}"#
    ProviderStubProtocol.reply = AIProviderRequestTests.anthropicReply(text: json)
    let service = try await makeService()

    let items = try await service.readPhotoTasks(images: [photo], instruction: "All due tomorrow", context: context)

    XCTAssertEqual(items.map(\.text), ["Fix signup email", "Book demo room"])
    XCTAssertTrue(items.allSatisfy { $0.kind == .task && !$0.hasTime })
    XCTAssertEqual(items.map(\.projectId), ["p1", nil])
    XCTAssertEqual(items.first?.dueDate, VoiceCaptureParser.parseDue("2026-12-23"))
    let messages = try XCTUnwrap(ProviderStubProtocol.lastBody?["messages"] as? [[String: Any]])
    let parts = try XCTUnwrap(messages.last?["content"] as? [[String: Any]])
    XCTAssertTrue((parts.last?["text"] as? String)?.contains("All due tomorrow") == true)
  }

  func testATextOnlyModelIsNamedAndTheKeyIsNotBlamed() async throws {
    ProviderStubProtocol.status = 400
    ProviderStubProtocol.reply = Data(#"{"error": {"message": "This model does not support image input"}}"#.utf8)
    let service = try await makeService()

    do {
      _ = try await service.readPhotoTasks(images: [photo], instruction: "", context: context)
      XCTFail("Expected an error")
    } catch {
      XCTAssertEqual(error as? AIWorkflowError, .modelCannotReadPhotos("claude-sonnet-5"))
    }
    let credential = try await service.fetchSnapshot().credentials.first
    XCTAssertNil(credential?.lastError)
  }

  func testOtherFailuresAreNotMistakenForATextOnlyModel() {
    XCTAssertTrue(PhotoCaptureParser.isImageRejection(AIProviderAPIError.unexpected(400, "m is not a multimodal model")))
    XCTAssertFalse(PhotoCaptureParser.isImageRejection(AIProviderAPIError.unexpected(400, "image exceeds 5 MB maximum")))
    XCTAssertFalse(PhotoCaptureParser.isImageRejection(AIProviderAPIError.unexpected(404, "model not found")))
    XCTAssertFalse(PhotoCaptureParser.isImageRejection(AIProviderAPIError.rateLimited))
  }

  func testAnUnreadableReplyIsADecodingError() {
    XCTAssertThrowsError(try PhotoCaptureParser.decode("Sorry, no.", context: context)) {
      XCTAssertEqual($0 as? AIProviderAPIError, .decoding)
    }
  }

  // MARK: - Preparing the picture

  func testALargePictureIsShrunkToJPEG() throws {
    let prepared = try XCTUnwrap(CapturePhoto(imageData: Self.png(width: 3_000, height: 1_500, alpha: 1)))

    let bitmap = try XCTUnwrap(NSBitmapImageRep(data: prepared.jpeg))
    XCTAssertEqual(prepared.jpeg.prefix(2), Data([0xFF, 0xD8]))
    XCTAssertEqual(bitmap.pixelsWide, 2_048)
    XCTAssertEqual(bitmap.pixelsHigh, 1_024)
  }

  func testTransparencyBecomesWhite() throws {
    let prepared = try XCTUnwrap(CapturePhoto(imageData: Self.png(width: 40, height: 40, alpha: 0)))

    let color = try XCTUnwrap(NSBitmapImageRep(data: prepared.jpeg)?.colorAt(x: 20, y: 20))
    XCTAssertGreaterThan(color.brightnessComponent, 0.98)
  }

  func testAFileThatIsNotAPictureIsRefused() {
    XCTAssertNil(CapturePhoto(imageData: Data("hello".utf8)))
  }

  // MARK: - Paste and drop

  func testPastingPrefersTextUnlessItIsOnlyALink() throws {
    let pasteboard = NSPasteboard.withUniqueName()
    defer { pasteboard.releaseGlobally() }
    let png = Self.png(width: 10, height: 10, alpha: 1)

    func put(_ text: String?) {
      pasteboard.clearContents()
      pasteboard.setData(png, forType: .png)
      if let text { pasteboard.setString(text, forType: .string) }
    }
    put(nil)
    XCTAssertEqual(CapturePhotoSource.data(on: pasteboard), [png])
    put("https://example.com/board.png")
    XCTAssertEqual(CapturePhotoSource.data(on: pasteboard), [png])
    put("A1\tB1")
    XCTAssertTrue(CapturePhotoSource.data(on: pasteboard).isEmpty)
  }

  func testCopiedFilesCountOnlyWhenTheyArePictures() throws {
    let pasteboard = NSPasteboard.withUniqueName()
    defer { pasteboard.releaseGlobally() }
    let png = Self.png(width: 10, height: 10, alpha: 1)
    let picture = try file("board.png", png)
    let note = try file("note.txt", Data("hi".utf8))

    pasteboard.clearContents()
    pasteboard.writeObjects([picture as NSURL])
    XCTAssertEqual(CapturePhotoSource.data(on: pasteboard), [png])
    pasteboard.clearContents()
    pasteboard.writeObjects([note as NSURL])
    XCTAssertTrue(CapturePhotoSource.data(on: pasteboard).isEmpty)
  }

  func testADroppedPictureFileIsRead() async throws {
    let png = Self.png(width: 10, height: 10, alpha: 1)
    let provider = try XCTUnwrap(NSItemProvider(contentsOf: try file("board.png", png)))

    let data = await CapturePhotoSource.data(from: provider)

    XCTAssertEqual(data, png)
  }

  // MARK: - Helpers

  private let context = VoiceCaptureContext(projects: [.init(id: "p1", name: "Launch")])

  private func send(_ provider: AICredentialProvider, images: [Data]? = nil) async throws {
    _ = try await AIProviderAPIClient.generateJSON(
      endpoint: AIProviderEndpoint(provider: provider, baseURL: "llm.example.com"),
      apiKey: "key",
      model: "claude-sonnet-5",
      systemPrompt: "system",
      userPrompt: "user",
      images: images ?? [photo],
      schema: ["type": "object"]
    )
  }

  private func sentParts(_ provider: AICredentialProvider, at key: String) async throws -> [[String: Any]] {
    try await send(provider)
    let messages = try XCTUnwrap(ProviderStubProtocol.lastBody?[key] as? [[String: Any]])
    return try XCTUnwrap(messages.last?["content"] as? [[String: Any]])
  }

  private func makeService() async throws -> AIWorkflowService {
    let service = AIWorkflowService(
      sqliteBackendAdapter: SQLiteBackendAdapter(databaseURL: try folder().appendingPathComponent("serenity.sqlite")),
      secretStore: KeychainSecretStore(service: "test.ai.photo", backend: PhotoSecretBackend())
    )
    _ = try await service.addCredential(provider: .anthropic, name: "Anthropic", apiKey: "k", modelPreference: "claude-sonnet-5")
    return service
  }

  private func folder() throws -> URL {
    let url = FileManager.default.temporaryDirectory.appendingPathComponent("serenity-photo-\(UUID().uuidString)", isDirectory: true)
    try FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
    addTeardownBlock { try? FileManager.default.removeItem(at: url) }
    return url
  }

  private func file(_ name: String, _ data: Data) throws -> URL {
    let url = try folder().appendingPathComponent(name)
    try data.write(to: url)
    return url
  }

  private static func png(width: Int, height: Int, alpha: CGFloat) -> Data {
    let context = CGContext(
      data: nil, width: width, height: height, bitsPerComponent: 8, bytesPerRow: 0,
      space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
    )!
    context.setFillColor(CGColor(red: 0.2, green: 0.4, blue: 0.8, alpha: alpha))
    context.fill(CGRect(x: 0, y: 0, width: width, height: height))
    return NSBitmapImageRep(cgImage: context.makeImage()!).representation(using: .png, properties: [:])!
  }
}

private final class PhotoSecretBackend: SecretStorageBackend {
  private var values: [String: Data] = [:]

  func set(service: String, key: String, data: Data) throws { values[key] = data }
  func get(service: String, key: String) throws -> Data? { values[key] }
  func delete(service: String, key: String) throws { values[key] = nil }
  func contains(service: String, key: String) throws -> Bool { values[key] != nil }
}
