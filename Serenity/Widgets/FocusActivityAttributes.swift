import ActivityKit
import Foundation

/// The focus session on the Lock Screen and in the Dynamic Island.
struct FocusActivityAttributes: ActivityAttributes {
  struct ContentState: Codable, Hashable {
    var title: String
    var caption: String
    var isPaused: Bool
    var isOpenEnded: Bool
    var endsAt: Date?
    var effectiveStart: Date
    var frozenSeconds: Double?
    var plannedSeconds: Double

    init(_ focus: PhoneWidgetSnapshot.Focus) {
      title = focus.title
      caption = focus.caption
      isPaused = focus.isPaused
      isOpenEnded = focus.isOpenEnded
      // Whole seconds, so re-deriving the same session does not count as a change.
      endsAt = focus.endsAt.map { Date(timeIntervalSince1970: $0.timeIntervalSince1970.rounded()) }
      effectiveStart = Date(timeIntervalSince1970: focus.effectiveStart.timeIntervalSince1970.rounded())
      frozenSeconds = focus.frozenSeconds
      plannedSeconds = focus.plannedSeconds
    }

    func focus(id: String) -> PhoneWidgetSnapshot.Focus {
      PhoneWidgetSnapshot.Focus(
        id: id, title: title, caption: caption, isPaused: isPaused, isOpenEnded: isOpenEnded,
        endsAt: endsAt, effectiveStart: effectiveStart, frozenSeconds: frozenSeconds, plannedSeconds: plannedSeconds
      )
    }
  }

  var blockID: String
}
