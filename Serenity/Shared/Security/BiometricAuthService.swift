import Foundation
import LocalAuthentication

enum BiometricAuthAvailability: Equatable, Sendable {
  case available
  case unavailable(reason: String)
}

enum BiometricAuthOutcome: Equatable, Sendable {
  case success
  /// The person, the system or the app closed the prompt. Not a failed try.
  case cancelled
  case failed
}

/// The lock screen asks for a finger or face by itself once each time it appears, and only in front
/// of the person. The system prompt takes focus and gives it back, so without this it would loop.
struct LockAutoPrompt: Equatable {
  private(set) var used = false

  mutating func shouldStart(inFront: Bool, sensorReady: Bool) -> Bool {
    guard !used, inFront, sensorReady else { return false }
    used = true
    return true
  }

  /// The person started one, or it is a fresh lock.
  mutating func markUsed() { used = true }
  mutating func reset() { used = false }
}

protocol BiometricAuthenticating {
  func canEvaluatePolicy(_ policy: LAPolicy, error: NSErrorPointer) -> Bool
  func evaluatePolicy(_ policy: LAPolicy, localizedReason: String) async throws -> Bool
}

extension LAContext: BiometricAuthenticating {}

final class BiometricAuthService {
  typealias ContextFactory = () -> BiometricAuthenticating

  private let contextFactory: ContextFactory

  init(contextFactory: @escaping ContextFactory = { LAContext() }) {
    self.contextFactory = contextFactory
  }

  /// Which sensor is ready right now, for the lock screen's symbol and words. `.none` also covers a
  /// closed laptop lid, no enrolled finger or face, and the system's own lockout.
  static func readyBiometry() -> LABiometryType {
    let context = LAContext()
    guard context.canEvaluatePolicy(.deviceOwnerAuthenticationWithBiometrics, error: nil) else { return .none }
    return context.biometryType
  }

  func availability() -> BiometricAuthAvailability {
    let context = contextFactory()
    var error: NSError?

    if context.canEvaluatePolicy(.deviceOwnerAuthentication, error: &error) {
      return .available
    }

    return .unavailable(reason: error?.localizedDescription ?? "Biometric or device authentication is unavailable.")
  }

  func authenticate(reason: String = "Unlock Serenity") async -> Bool {
    await attempt(reason: reason) == .success
  }

  func attempt(reason: String = "Unlock Serenity") async -> BiometricAuthOutcome {
    let context = contextFactory()
    do {
      return try await context.evaluatePolicy(.deviceOwnerAuthentication, localizedReason: reason) ? .success : .failed
    } catch let error as LAError where [.userCancel, .systemCancel, .appCancel].contains(error.code) {
      return .cancelled
    } catch {
      return .failed
    }
  }
}
