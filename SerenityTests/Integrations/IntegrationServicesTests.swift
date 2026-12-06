import XCTest
@testable import SerenityMac

@MainActor
final class IntegrationServicesTests: XCTestCase {
  func testGoogleTokenConnectAndSessionRoundTrip() async throws {
    let backend = InMemorySecretStorageBackend()
    let store = KeychainSecretStore(service: "test.integrations", backend: backend)

    let service = GoogleIntegrationService(
      secretStore: store,
      requestHandler: { _ in throw IntegrationServiceError.invalidResponse }
    )

    let expiresAt = Date(timeIntervalSince1970: 1_777_777_777)
    _ = try await service.connectWithToken(
      accessToken: "access-token",
      refreshToken: "refresh-token",
      expiresAt: expiresAt,
      userEmail: "user@example.com"
    )

    let storedSession = try await service.currentSession()
    let session = try XCTUnwrap(storedSession)
    XCTAssertEqual(session.accessToken, "access-token")
    XCTAssertEqual(session.refreshToken, "refresh-token")
    XCTAssertEqual(session.expiresAt, expiresAt)
    XCTAssertEqual(session.userEmail, "user@example.com")
  }

  func testGitHubTokenAddAndListRoundTrip() async throws {
    let backend = InMemorySecretStorageBackend()
    let store = KeychainSecretStore(service: "test.integrations", backend: backend)

    let service = GitHubIntegrationService(
      secretStore: store,
      requestHandler: { request in
        if request.url?.path == "/user" {
          let data = #"{"login":"octocat"}"#.data(using: .utf8)!
          return (data, HTTPURLResponse(url: request.url!, statusCode: 200, httpVersion: nil, headerFields: nil)!)
        }

        throw IntegrationServiceError.invalidResponse
      }
    )

    let created = try await service.addToken("ghp_token_value", displayName: "Primary")
    XCTAssertEqual(created.count, 1)
    XCTAssertEqual(created.first?.username, "octocat")
    XCTAssertEqual(created.first?.displayName, "Primary")
    XCTAssertTrue(created.first?.isActive == true)

    let listed = try await service.listTokens()
    XCTAssertEqual(listed.count, 1)
    XCTAssertEqual(listed.first?.maskedToken, "••••alue")
  }

  func testGoogleCalendarSyncCreatesTasksForNewEventsOnly() async throws {
    let backend = InMemorySecretStorageBackend()
    let store = KeychainSecretStore(service: "test.integrations", backend: backend)

    let service = GoogleIntegrationService(
      secretStore: store,
      requestHandler: { request in
        let payload = #"""
        {
          "items": [
            {
              "id": "evt_1",
              "status": "confirmed",
              "summary": "Calendar Event One",
              "description": "Planning call",
              "start": { "dateTime": "2026-02-15T10:00:00Z" }
            },
            {
              "id": "evt_2",
              "status": "confirmed",
              "summary": "Calendar Event Two",
              "description": "Standup",
              "start": { "date": "2026-02-16" }
            }
          ]
        }
        """#.data(using: .utf8)!
        return (payload, HTTPURLResponse(url: request.url!, statusCode: 200, httpVersion: nil, headerFields: nil)!)
      }
    )

    _ = try await service.connectWithToken(
      accessToken: "access-token",
      refreshToken: nil,
      expiresAt: nil,
      userEmail: "user@example.com"
    )

    let existingTask = TaskEntity(
      id: "existing-1",
      title: "Existing",
      description: nil,
      completed: false,
      completedAt: nil,
      priority: .medium,
      dueDate: nil,
      projectId: nil,
      tags: ["google-event-evt_1"],
      createdAt: Date(),
      updatedAt: Date(),
      subtasks: [],
      recurring: nil,
      userId: nil
    )

    let payload = try await service.syncCalendarTasks(
      existingTasks: [existingTask],
      existingProjects: []
    )

    XCTAssertEqual(payload.importedCount, 1)
    XCTAssertEqual(payload.tasks.map(\.title), ["Calendar Event Two", "Existing"], "the existing event keeps its title and only takes the new time")
    XCTAssertNotNil(payload.tasks.last?.dueDate)
    XCTAssertEqual(payload.project?.name, "Google Calendar")
  }
}

extension IntegrationServicesTests {
  func testGoogleCalendarSyncKeepsEndAndAttendeesAndFollowsMoves() async throws {
    let store = KeychainSecretStore(service: "test.integrations", backend: InMemorySecretStorageBackend())
    let service = GoogleIntegrationService(
      secretStore: store,
      requestHandler: { request in
        let payload = #"""
        {
          "items": [
            {
              "id": "new", "status": "confirmed", "summary": "Design sync",
              "start": { "dateTime": "2026-12-07T13:00:00Z" }, "end": { "dateTime": "2026-12-07T14:00:00Z" },
              "attendees": [{ "self": true }, {}, {}, { "resource": true }]
            },
            {
              "id": "moved", "status": "confirmed", "summary": "Planning",
              "start": { "dateTime": "2026-12-07T15:00:00Z" }, "end": { "dateTime": "2026-12-07T15:30:00Z" }
            },
            {
              "id": "gone", "status": "cancelled", "summary": "Retro",
              "start": { "dateTime": "2026-12-07T16:00:00Z" }
            },
            {
              "id": "same", "status": "confirmed", "summary": "Same",
              "start": { "dateTime": "2026-12-07T09:00:00Z" }, "end": { "dateTime": "2026-12-07T09:30:00Z" }
            }
          ]
        }
        """#.data(using: .utf8)!
        return (payload, HTTPURLResponse(url: request.url!, statusCode: 200, httpVersion: nil, headerFields: nil)!)
      }
    )
    _ = try await service.connectWithToken(accessToken: "a", refreshToken: nil, expiresAt: nil, userEmail: nil)

    func existing(_ id: String, title: String, start: Date, tags: [String] = []) -> TaskEntity {
      TaskEntity(id: "google-event-\(id)", title: title, description: nil, completed: false, completedAt: nil, priority: .medium, dueDate: start, projectId: nil, tags: ["google-calendar", "google-event-\(id)"] + tags, createdAt: Date(), updatedAt: Date(), subtasks: [], recurring: nil, userId: nil)
    }
    let iso = ISO8601DateFormatter()
    let sameStart = iso.date(from: "2026-12-07T09:00:00Z")!
    let payload = try await service.syncCalendarTasks(
      existingTasks: [
        existing("moved", title: "My name for it", start: iso.date(from: "2026-12-07T11:00:00Z")!),
        existing("gone", title: "Retro", start: iso.date(from: "2026-12-07T16:00:00Z")!),
        existing("same", title: "Same", start: sameStart, tags: CalendarEventInfo.tags(end: iso.date(from: "2026-12-07T09:30:00Z"), otherAttendees: 0)),
      ],
      existingProjects: []
    )

    let byID = Dictionary(uniqueKeysWithValues: payload.tasks.map { ($0.id, $0) })
    XCTAssertEqual(payload.importedCount, 1)
    XCTAssertNil(byID["google-event-same"], "an unchanged event isn't saved again")

    let fresh = try XCTUnwrap(byID["google-event-new"])
    XCTAssertEqual(CalendarEventInfo.end(of: fresh), iso.date(from: "2026-12-07T14:00:00Z"))
    XCTAssertEqual(CalendarEventInfo.otherAttendees(of: fresh), 2, "you and the room don't count")

    let moved = try XCTUnwrap(byID["google-event-moved"])
    XCTAssertEqual(moved.title, "My name for it")
    XCTAssertEqual(moved.dueDate, iso.date(from: "2026-12-07T15:00:00Z"))
    XCTAssertEqual(CalendarEventInfo.end(of: moved), iso.date(from: "2026-12-07T15:30:00Z"))

    XCTAssertEqual(byID["google-event-gone"]?.completed, true)
  }
}

private final class InMemorySecretStorageBackend: SecretStorageBackend {
  private var values: [String: Data] = [:]

  private func namespacedKey(service: String, key: String) -> String {
    "\(service):\(key)"
  }

  func set(service: String, key: String, data: Data) throws {
    values[namespacedKey(service: service, key: key)] = data
  }

  func get(service: String, key: String) throws -> Data? {
    values[namespacedKey(service: service, key: key)]
  }

  func delete(service: String, key: String) throws {
    values.removeValue(forKey: namespacedKey(service: service, key: key))
  }

  func contains(service: String, key: String) throws -> Bool {
    values[namespacedKey(service: service, key: key)] != nil
  }
}
