import LocalAuthentication
import XCTest
@testable import SerenityMac

final class BiometricAuthServiceTests: XCTestCase {
  func testAvailabilityAvailableWhenContextSupportsBiometrics() {
    let service = BiometricAuthService {
      MockBiometricContext(canEvaluate: true, evaluateResult: true)
    }

    XCTAssertEqual(service.availability(), .available)
  }

  func testAvailabilityUnavailableWhenContextRejectsBiometrics() {
    let service = BiometricAuthService {
      MockBiometricContext(canEvaluate: false, evaluateResult: false, errorMessage: "Biometry not enrolled")
    }

    XCTAssertEqual(service.availability(), .unavailable(reason: "Biometry not enrolled"))
  }

  func testAuthenticateReturnsTrueOnSuccessfulEvaluation() async {
    let service = BiometricAuthService {
      MockBiometricContext(canEvaluate: true, evaluateResult: true)
    }

    let result = await service.authenticate(reason: "Test unlock")
    XCTAssertTrue(result)
  }

  func testCancelledPromptIsNotAFailedTry() async {
    for code in [LAError.Code.userCancel, .systemCancel, .appCancel] {
      let service = BiometricAuthService { MockBiometricContext(canEvaluate: true, evaluateError: LAError(code)) }
      let outcome = await service.attempt(reason: "Test unlock")
      XCTAssertEqual(outcome, .cancelled, "\(code)")
      let authenticated = await service.authenticate(reason: "Test unlock")
      XCTAssertFalse(authenticated, "a cancel must never unlock")
    }
  }

  func testRefusedPromptIsAFailedTry() async {
    for code in [LAError.Code.authenticationFailed, .biometryLockout, .passcodeNotSet, .notInteractive] {
      let service = BiometricAuthService { MockBiometricContext(canEvaluate: true, evaluateError: LAError(code)) }
      let outcome = await service.attempt(reason: "Test unlock")
      XCTAssertEqual(outcome, .failed, "\(code)")
    }
    let refused = BiometricAuthService { MockBiometricContext(canEvaluate: true, evaluateResult: false) }
    let outcome = await refused.attempt(reason: "Test unlock")
    XCTAssertEqual(outcome, .failed)
  }

  @MainActor
  func testDismissingTheLockPromptNeverUsesUpPasswordAttempts() async throws {
    let folder = FileManager.default.temporaryDirectory.appendingPathComponent("serenity-lock-\(UUID().uuidString)", isDirectory: true)
    try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
    let suite = "serenity.lock.\(UUID().uuidString)"
    let defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
    defer {
      defaults.removePersistentDomain(forName: suite)
      try? FileManager.default.removeItem(at: folder)
    }
    let lock = LocalLockManager(store: LocalLockStore(defaults: defaults))
    _ = await lock.setEnabled(true, password: "sample")
    var context = MockBiometricContext(canEvaluate: true, evaluateError: LAError(.userCancel))
    let database = SQLiteBackendAdapter(databaseURL: folder.appendingPathComponent("serenity.sqlite"))
    let state = AppState(
      sqliteBackendAdapter: database,
      localLockManager: lock,
      biometricAuthService: BiometricAuthService { context }
    )
    state.settings.localLockEnabled = true
    state.localLockStatus = await lock.lock()

    for _ in 1...6 {
      let outcome = await state.unlockAppWithBiometrics()
      XCTAssertEqual(outcome, .cancelled)
    }
    XCTAssertEqual(state.localLockStatus, .locked(attemptsRemaining: 5))
    XCTAssertNil(state.activeToast, "a dismissed prompt did not fail")
    let dismissed = try database.makeSecurityAuditRepository().fetchRecent(limit: 10)
    XCTAssertEqual(dismissed.map(\.message), Array(repeating: "Biometric prompt dismissed", count: 6))
    XCTAssertTrue(dismissed.allSatisfy { $0.severity == .info && $0.eventType == .biometricUnlock })

    context = MockBiometricContext(canEvaluate: true, evaluateError: LAError(.authenticationFailed))
    let refused = await state.unlockAppWithBiometrics()
    XCTAssertEqual(refused, .failed)
    let failure = try XCTUnwrap(database.makeSecurityAuditRepository().fetchRecent(limit: 1).first)
    XCTAssertEqual(failure.message, "Biometric authentication failed")
    XCTAssertEqual(failure.severity, .warning)
    state.activeToast = nil

    context = MockBiometricContext(canEvaluate: true, evaluateResult: true)
    let outcome = await state.unlockAppWithBiometrics()
    XCTAssertEqual(outcome, .success)
    XCTAssertEqual(state.localLockStatus, .unlocked)
    XCTAssertNil(state.activeToast, "the ring's tick says it")
  }

  func testLockScreenPromptsByItselfOnceEachTimeItAppears() {
    var prompt = LockAutoPrompt()
    XCTAssertFalse(prompt.shouldStart(inFront: false, sensorReady: true), "opened at login, or behind another app")
    XCTAssertFalse(prompt.shouldStart(inFront: true, sensorReady: false), "no sensor shows the password field")
    XCTAssertTrue(prompt.shouldStart(inFront: true, sensorReady: true))
    // A cancelled system prompt hands focus back to the window.
    XCTAssertFalse(prompt.shouldStart(inFront: false, sensorReady: true))
    XCTAssertFalse(prompt.shouldStart(inFront: true, sensorReady: true))
    prompt.reset()
    XCTAssertTrue(prompt.shouldStart(inFront: true, sensorReady: true), "locked again")
  }

  func testLockScreenDoesNotPromptByItselfAfterThePersonStartedOne() {
    var prompt = LockAutoPrompt()
    prompt.markUsed()
    XCTAssertFalse(prompt.shouldStart(inFront: true, sensorReady: true))
  }
}

private final class MockBiometricContext: BiometricAuthenticating {
  private let canEvaluate: Bool
  private let evaluateResult: Bool
  private let errorMessage: String?
  private let evaluateError: Error?

  init(canEvaluate: Bool, evaluateResult: Bool = false, errorMessage: String? = nil, evaluateError: Error? = nil) {
    self.canEvaluate = canEvaluate
    self.evaluateResult = evaluateResult
    self.errorMessage = errorMessage
    self.evaluateError = evaluateError
  }

  func canEvaluatePolicy(_ policy: LAPolicy, error: NSErrorPointer) -> Bool {
    if !canEvaluate, let errorMessage {
      error?.pointee = NSError(domain: "SerenityTest", code: 1, userInfo: [NSLocalizedDescriptionKey: errorMessage])
    }
    return canEvaluate
  }

  func evaluatePolicy(_ policy: LAPolicy, localizedReason: String) async throws -> Bool {
    if let evaluateError { throw evaluateError }
    return evaluateResult
  }
}
