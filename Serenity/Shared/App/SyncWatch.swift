import Foundation

/// Tells an iCloud fault that needs a person from one that passes by itself.
struct SyncWatch: Codable, Equatable {
  enum Trouble: Codable, Equatable {
    /// Signed out, or not allowed on this device.
    case off(reason: String)
    case failing(since: Date)
    case stuck(Int)
    case unread(Int)
  }

  /// How long a fault may last before Today mentions it.
  static let patience: TimeInterval = 86_400
  static let storageKey = "serenity.icloud.watch"

  private var failingSince: Date?
  private var stuckSince: Date?
  private(set) var trouble: Trouble?

  /// A sync under way changes nothing, so the line on Today keeps still.
  mutating func note(_ state: ICloudSyncState, now: Date = Date()) {
    switch state {
    case .idle, .syncing:
      return
    case .succeeded(_, let pending, let setAside):
      failingSince = nil
      stuckSince = pending > 0 ? stuckSince ?? now : nil
      trouble = setAside > 0 ? .unread(setAside) : Self.isLong(stuckSince, now) ? .stuck(pending) : nil
    case .unavailable(let reason, needsPerson: true):
      failingSince = nil
      trouble = .off(reason: reason)
    case .unavailable, .failed:
      let since = failingSince ?? now
      failingSince = since
      trouble = Self.isLong(since, now) ? .failing(since: since) : nil
    }
  }

  private static func isLong(_ since: Date?, _ now: Date) -> Bool { since.map { now.timeIntervalSince($0) >= patience } ?? false }
}

extension SyncWatch.Trouble {
  /// `device` as in "this Mac".
  func words(device: String, now: Date = Date()) -> (title: String, reason: String) {
    switch self {
    case .off(let reason):
      ("iCloud is off on \(device)", "\(reason) Until that changes, what you add stays on \(device).")
    case .failing(let since):
      ("iCloud has not synced since \(since.formatted(now.timeIntervalSince(since) < 6 * 86_400 ? .dateTime.weekday(.wide) : .dateTime.day().month(.wide)))", "Changes may be missing here and on your other devices.")
    case .stuck(let count):
      (count == 1 ? "1 change cannot reach iCloud" : "\(count) changes cannot reach iCloud", "Safe on \(device), but not on your other devices.")
    case .unread(let count):
      (count == 1 ? "1 change from another device could not be read" : "\(count) changes from another device could not be read", "Check that Serenity is up to date on \(device).")
    }
  }
}

extension AppState {
  func noteSync(_ state: ICloudSyncState) {
    iCloudSyncState = state
    var next = syncWatch
    next.note(state)
    guard next != syncWatch else { return }
    syncWatch = next
    UserDefaults.standard.set(try? JSONEncoder().encode(next), forKey: SyncWatch.storageKey)
  }

  static func storedSyncWatch() -> SyncWatch {
    UserDefaults.standard.data(forKey: SyncWatch.storageKey).flatMap { try? JSONDecoder().decode(SyncWatch.self, from: $0) } ?? SyncWatch()
  }
}
