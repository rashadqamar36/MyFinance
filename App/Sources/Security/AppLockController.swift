import Foundation
import LocalAuthentication
import Observation
import MyFinanceCore

/// Owns the lock state: PIN, Face ID / Touch ID, auto-lock on return, inactivity timeout.
@MainActor
@Observable
final class AppLockController {
    private(set) var isLocked = true
    private(set) var lastResult: PINCheckResult?
    private(set) var biometryType: LABiometryType = .none
    var policy: AppLockPolicy { didSet { try? Keychain.setCodable(policy, for: Keys.policy) } }
    var biometricsEnabled: Bool { didSet { try? Keychain.setCodable(biometricsEnabled, for: Keys.biometrics) } }

    private let hasher = PBKDF2Hasher()
    private var backgroundedAt: Date?
    private var lastInteraction = Date()

    enum Keys {
        static let credential = "pin.credential"
        static let attempts = "pin.attempts"
        static let policy = "lock.policy"
        static let biometrics = "lock.biometrics"
    }

    init() {
        policy = (try? Keychain.codable(AppLockPolicy.self, for: Keys.policy)) ?? AppLockPolicy()
        biometricsEnabled = (try? Keychain.codable(Bool.self, for: Keys.biometrics)) ?? false
        refreshBiometryType()
        if !hasPIN { isLocked = false } // nothing to protect until setup creates a PIN
    }

    var hasPIN: Bool { (try? Keychain.data(for: Keys.credential)) != nil }

    var attemptState: PINAttemptState {
        (try? Keychain.codable(PINAttemptState.self, for: Keys.attempts)) ?? PINAttemptState()
    }

    func refreshBiometryType() {
        let context = LAContext()
        _ = context.canEvaluatePolicy(.deviceOwnerAuthenticationWithBiometrics, error: nil)
        biometryType = context.biometryType
    }

    // MARK: PIN

    /// Creates or changes the PIN. Hashing takes ~0.3 s, so it runs off the main thread.
    func setPIN(_ pin: String, confirmation: String) async throws {
        try PINRules.validate(pin, confirmation: confirmation)
        let hasher = self.hasher
        let credential = try await Task.detached { try PINCredentialService.makeCredential(pin: pin, hasher: hasher) }.value
        try Keychain.setCodable(credential, for: Keys.credential)
        try Keychain.setCodable(PINAttemptState(), for: Keys.attempts)
    }

    func unlock(withPIN pin: String) async {
        guard let credential = try? Keychain.codable(StoredPINCredential.self, for: Keys.credential) else { return }
        let initial = attemptState
        let hasher = self.hasher
        let now = Date()
        let outcome: (PINCheckResult, PINAttemptState)
        do {
            outcome = try await Task.detached { () throws -> (PINCheckResult, PINAttemptState) in
                var s = initial
                let r = try PINGate.check(pin: pin, credential: credential, hasher: hasher, state: &s, now: now)
                return (r, s)
            }.value
        } catch { return }
        let (result, state) = outcome
        // Persist the attempt count before reacting, so killing the app cannot reset it.
        try? Keychain.setCodable(state, for: Keys.attempts)
        lastResult = result
        if result == .success { unlockNow() }
    }

    // MARK: Biometrics

    func unlockWithBiometrics(reason: String) async {
        guard biometricsEnabled, !attemptState.isLocked(now: Date()) else { return }
        let context = LAContext()
        context.localizedFallbackTitle = "" // PIN pad is our fallback
        do {
            if try await context.evaluatePolicy(.deviceOwnerAuthenticationWithBiometrics, localizedReason: reason) {
                unlockNow()
            }
        } catch {
            // Cancelled or failed: stay on the PIN pad.
        }
    }

    /// Re-authenticate before opening a sensitive section while already unlocked.
    func confirmIdentity(reason: String) async -> Bool {
        let context = LAContext()
        return (try? await context.evaluatePolicy(.deviceOwnerAuthentication, localizedReason: reason)) ?? false
    }

    // MARK: Lifecycle

    func didEnterBackground() { backgroundedAt = Date() }

    func willEnterForeground() {
        guard hasPIN else { return }
        if policy.shouldLockOnReturn(backgroundedAt: backgroundedAt, now: Date()) { lock() }
    }

    func recordInteraction() { lastInteraction = Date() }

    func checkInactivity() {
        guard hasPIN, !isLocked else { return }
        if policy.shouldLockForInactivity(lastInteraction: lastInteraction, now: Date()) { lock() }
    }

    func lock() { isLocked = true; lastResult = nil }

    private func unlockNow() {
        isLocked = false
        lastInteraction = Date()
        lastResult = nil
    }
}
