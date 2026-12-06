import Foundation
import XCTest
@testable import SerenityMac

final class JournalPreviewTests: XCTestCase {
  func testInlineRendersMarkdownWithoutMarkers() {
    let preview = JournalPreview.inline("## Session\n**P0 · Fix tagging** and *soon*\n- one\n- two")
    let text = String(preview.characters)
    XCTAssertEqual(text, "Session · P0 · Fix tagging and soon · one · two")
    XCTAssertFalse(text.contains("**"))
    let bold = preview.runs.contains { run in
      run.inlinePresentationIntent?.contains(.stronglyEmphasized) == true && String(preview[run.range].characters) == "P0 · Fix tagging"
    }
    XCTAssertTrue(bold)
  }

  func testStandupItemsSplitLabelTitleAndText() {
    let content = "**P0 · Fix Known Lead tagging**\nComplete the fix.\nThen verify.\n\n**Blockers · No blockers**\nThere are no blockers."
    XCTAssertEqual(JournalPreview.standupItems(content), [
      .init(label: "P0", title: "Fix Known Lead tagging", text: "Complete the fix. Then verify."),
      .init(label: "Blockers", title: "No blockers", text: "There are no blockers."),
    ])
    XCTAssertEqual(JournalPreview.standupItems("Just a plain note."), [])
  }

  func testDayHeadingsAndTagCounts() {
    var calendar = Calendar(identifier: .gregorian)
    calendar.timeZone = .current
    let now = calendar.date(from: DateComponents(year: 2026, month: 11, day: 29, hour: 12))!
    XCTAssertEqual(JournalPreview.dayHeading(now, now: now, calendar: calendar).title, "Today")
    XCTAssertEqual(JournalPreview.dayHeading(calendar.date(byAdding: .day, value: -1, to: now)!, now: now, calendar: calendar).title, "Yesterday")

    func entry(_ tags: [String]) -> JournalEntryEntity {
      JournalEntryEntity(id: UUID().uuidString, title: nil, content: "", date: now, tags: tags, createdAt: now, updatedAt: now, pinned: false, mood: nil, attachments: [], userId: nil)
    }
    let counts = JournalPreview.tagCounts([entry(["work", "Standup"]), entry(["standup"])])
    XCTAssertEqual(counts.map(\.tag), ["Standup", "work"])
    XCTAssertEqual(counts.map(\.count), [2, 1])
  }
}
