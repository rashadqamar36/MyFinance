import Foundation

/// Rules for choosing a PIN (Part 20).
public enum PINRules {
    public static let allowedLengths = 4...6

    public enum Problem: Error, Equatable, Sendable {
        case wrongLength
        case notDigits
        case tooSimple
        case mismatch
    }

    /// Validates a new PIN. Rejects all-same digits (1111), straight runs (1234, 9876)
    /// and a short list of very common PINs.
    public static func validate(_ pin: String, confirmation: String? = nil) throws {
        guard allowedLengths.contains(pin.count) else { throw Problem.wrongLength }
        guard pin.allSatisfy({ $0.isASCII && $0.isNumber }) else { throw Problem.notDigits }
        let digits = pin.compactMap { $0.wholeNumberValue }
        if Set(digits).count == 1 { throw Problem.tooSimple }
        let steps = zip(digits, digits.dropFirst()).map { $1 - $0 }
        if steps.allSatisfy({ $0 == 1 }) || steps.allSatisfy({ $0 == -1 }) { throw Problem.tooSimple }
        if commonPINs.contains(pin) { throw Problem.tooSimple }
        if let confirmation, confirmation != pin { throw Problem.mismatch }
    }

    static let commonPINs: Set<String> = ["1212", "1004", "2000", "6969", "1122", "1313", "4321", "2001", "1010",
                                          "121212", "112233", "123123", "000000", "654321", "696969", "159753"]
}

/// What is stored for a PIN: never the PIN itself.
public struct StoredPINCredential: Codable, Equatable, Sendable {
    public var salt: Data
    public var hash: Data
    public var iterations: Int
    public var algorithm: String

    public init(salt: Data, hash: Data, iterations: Int, algorithm: String) {
        self.salt = salt
        self.hash = hash
        self.iterations = iterations
        self.algorithm = algorithm
    }
}

/// Key-derivation function used to hash PINs. The app supplies PBKDF2-HMAC-SHA256
/// from CommonCrypto; the engine never implements cryptography itself.
public protocol PINHasher: Sendable {
    var algorithm: String { get }
    func derive(pin: String, salt: Data, iterations: Int) throws -> Data
    func randomSalt() throws -> Data
}

public enum PINCredentialService {
    /// 600,000 iterations follows current OWASP guidance for PBKDF2-HMAC-SHA256.
    public static let defaultIterations = 600_000

    public static func makeCredential(pin: String, hasher: PINHasher, iterations: Int = defaultIterations) throws -> StoredPINCredential {
        try PINRules.validate(pin)
        let salt = try hasher.randomSalt()
        return StoredPINCredential(salt: salt, hash: try hasher.derive(pin: pin, salt: salt, iterations: iterations),
                                   iterations: iterations, algorithm: hasher.algorithm)
    }

    public static func verify(pin: String, against credential: StoredPINCredential, hasher: PINHasher) throws -> Bool {
        guard credential.algorithm == hasher.algorithm else { return false }
        let candidate = try hasher.derive(pin: pin, salt: credential.salt, iterations: credential.iterations)
        return constantTimeEquals(candidate, credential.hash)
    }

    /// Compares without returning early, so timing does not reveal how many bytes matched.
    public static func constantTimeEquals(_ a: Data, _ b: Data) -> Bool {
        guard a.count == b.count else { return false }
        var diff: UInt8 = 0
        for (x, y) in zip(a, b) { diff |= x ^ y }
        return diff == 0
    }
}

/// Failed-attempt tracking with escalating lockouts. Stored in the Keychain so
/// deleting app preferences or relaunching does not reset it.
public struct PINAttemptState: Codable, Equatable, Sendable {
    public var consecutiveFailures: Int
    public var lockedUntil: Date?

    public init(consecutiveFailures: Int = 0, lockedUntil: Date? = nil) {
        self.consecutiveFailures = consecutiveFailures
        self.lockedUntil = lockedUntil
    }

    /// Free attempts before the first lockout.
    public static let freeAttempts = 5

    /// Lockout after the n-th consecutive failure: 5 → 30 s, 6 → 1 min, 7 → 5 min,
    /// 8 → 15 min, 9 and above → 1 hour.
    public static func lockoutDuration(afterFailures n: Int) -> TimeInterval {
        switch n {
        case ..<freeAttempts: return 0
        case freeAttempts: return 30
        case freeAttempts + 1: return 60
        case freeAttempts + 2: return 5 * 60
        case freeAttempts + 3: return 15 * 60
        default: return 60 * 60
        }
    }

    public func remainingLockout(now: Date) -> TimeInterval {
        guard let lockedUntil else { return 0 }
        return max(0, lockedUntil.timeIntervalSince(now))
    }

    public func isLocked(now: Date) -> Bool { remainingLockout(now: now) > 0 }

    public mutating func recordFailure(now: Date) {
        consecutiveFailures += 1
        let wait = Self.lockoutDuration(afterFailures: consecutiveFailures)
        lockedUntil = wait > 0 ? now.addingTimeInterval(wait) : nil
    }

    public mutating func recordSuccess() {
        consecutiveFailures = 0
        lockedUntil = nil
    }
}

/// Outcome of a PIN entry.
public enum PINCheckResult: Equatable, Sendable {
    case success
    case wrongPIN(attemptsBeforeLockout: Int)
    case lockedOut(seconds: Int)
}

public enum PINGate {
    /// Checks a PIN while honouring lockouts. While locked, the PIN is not even
    /// evaluated, so guesses during a lockout cannot succeed.
    public static func check(pin: String, credential: StoredPINCredential, hasher: PINHasher,
                             state: inout PINAttemptState, now: Date) throws -> PINCheckResult {
        if state.isLocked(now: now) { return .lockedOut(seconds: Int(state.remainingLockout(now: now).rounded(.up))) }
        if try PINCredentialService.verify(pin: pin, against: credential, hasher: hasher) {
            state.recordSuccess()
            return .success
        }
        state.recordFailure(now: now)
        if state.isLocked(now: now) { return .lockedOut(seconds: Int(state.remainingLockout(now: now).rounded(.up))) }
        return .wrongPIN(attemptsBeforeLockout: PINAttemptState.freeAttempts - state.consecutiveFailures)
    }
}

/// Configurable auto-lock (Part 20).
public enum AutoLockDuration: Int, Codable, CaseIterable, Sendable {
    case immediately = 0
    case seconds30 = 30
    case minute1 = 60
    case minutes5 = 300
    case minutes15 = 900

    public var seconds: TimeInterval { TimeInterval(rawValue) }
}

public struct AppLockPolicy: Codable, Equatable, Sendable {
    public var autoLock: AutoLockDuration
    /// Session timeout while the app stays open with no interaction.
    public var inactivityTimeout: TimeInterval?

    public init(autoLock: AutoLockDuration = .immediately, inactivityTimeout: TimeInterval? = 10 * 60) {
        self.autoLock = autoLock
        self.inactivityTimeout = inactivityTimeout
    }

    /// Should the app require authentication on returning to the foreground?
    /// Uses a monotonic-style comparison: a clock moved backwards also locks.
    public func shouldLockOnReturn(backgroundedAt: Date?, now: Date) -> Bool {
        guard let backgroundedAt else { return true }
        let away = now.timeIntervalSince(backgroundedAt)
        return away < 0 || away >= autoLock.seconds
    }

    public func shouldLockForInactivity(lastInteraction: Date, now: Date) -> Bool {
        guard let timeout = inactivityTimeout else { return false }
        let idle = now.timeIntervalSince(lastInteraction)
        return idle < 0 || idle >= timeout
    }
}

/// Privacy mode options (Part 20).
public struct PrivacyOptions: Codable, Equatable, Sendable {
    public var hideBalances: Bool
    public var hideTransactionAmounts: Bool
    /// Blur the app when it goes to the app switcher.
    public var blurInAppSwitcher: Bool
    /// Seconds a tapped amount stays revealed.
    public var revealSeconds: Int
    /// Require Face ID / PIN before opening sensitive sections (backup, data management, settings > security).
    public var protectSensitiveSections: Bool

    public init(hideBalances: Bool = false, hideTransactionAmounts: Bool = false, blurInAppSwitcher: Bool = true,
                revealSeconds: Int = 5, protectSensitiveSections: Bool = true) {
        self.hideBalances = hideBalances
        self.hideTransactionAmounts = hideTransactionAmounts
        self.blurInAppSwitcher = blurInAppSwitcher
        self.revealSeconds = min(max(revealSeconds, 1), 60)
        self.protectSensitiveSections = protectSensitiveSections
    }
}
