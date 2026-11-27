import XCTest
@testable import MyFinanceCore

/// Deterministic stand-in for CommonCrypto PBKDF2, so lockout and verification
/// logic can be tested on any platform. The real hasher is tested in the app target.
struct FakeHasher: PINHasher {
    var algorithm = "fake-kdf"
    func derive(pin: String, salt: Data, iterations: Int) throws -> Data {
        var out = Data(salt)
        out.append(contentsOf: Array(pin.utf8).map { $0 ^ UInt8(truncatingIfNeeded: iterations) })
        return out
    }
    func randomSalt() throws -> Data { Data((0..<16).map { _ in UInt8.random(in: 0...255) }) }
}

final class PINRulesTests: XCTestCase {
    func testValidPINs() {
        for pin in ["2580", "73914", "908172"] { XCTAssertNoThrow(try PINRules.validate(pin), pin) }
    }

    func testRejectsBadPINs() {
        XCTAssertThrowsError(try PINRules.validate("123")) { XCTAssertEqual($0 as? PINRules.Problem, .wrongLength) }
        XCTAssertThrowsError(try PINRules.validate("1234567")) { XCTAssertEqual($0 as? PINRules.Problem, .wrongLength) }
        XCTAssertThrowsError(try PINRules.validate("12a4")) { XCTAssertEqual($0 as? PINRules.Problem, .notDigits) }
        XCTAssertThrowsError(try PINRules.validate("١٢٣٨")) { XCTAssertEqual($0 as? PINRules.Problem, .notDigits) }
        for simple in ["0000", "1111", "1234", "4321", "98765", "123456", "1212"] {
            XCTAssertThrowsError(try PINRules.validate(simple), simple) { XCTAssertEqual($0 as? PINRules.Problem, .tooSimple) }
        }
        XCTAssertThrowsError(try PINRules.validate("2580", confirmation: "2581")) { XCTAssertEqual($0 as? PINRules.Problem, .mismatch) }
    }
}

final class PINCredentialTests: XCTestCase {
    let hasher = FakeHasher()

    func testCredentialNeverContainsThePIN() throws {
        let c = try PINCredentialService.makeCredential(pin: "2580", hasher: hasher)
        let encoded = String(decoding: try JSONEncoder().encode(c), as: UTF8.self)
        XCTAssertFalse(encoded.contains("2580"))
        XCTAssertEqual(c.salt.count, 16)
        XCTAssertEqual(c.iterations, 600_000)
    }

    func testSaltsDifferSoEqualPINsHashDifferently() throws {
        let a = try PINCredentialService.makeCredential(pin: "2580", hasher: hasher)
        let b = try PINCredentialService.makeCredential(pin: "2580", hasher: hasher)
        XCTAssertNotEqual(a.hash, b.hash)
    }

    func testVerify() throws {
        let c = try PINCredentialService.makeCredential(pin: "2580", hasher: hasher)
        XCTAssertTrue(try PINCredentialService.verify(pin: "2580", against: c, hasher: hasher))
        XCTAssertFalse(try PINCredentialService.verify(pin: "2581", against: c, hasher: hasher))
        XCTAssertFalse(try PINCredentialService.verify(pin: "2580", against: c, hasher: FakeHasher(algorithm: "other")))
    }

    func testConstantTimeEquals() {
        XCTAssertTrue(PINCredentialService.constantTimeEquals(Data([1, 2, 3]), Data([1, 2, 3])))
        XCTAssertFalse(PINCredentialService.constantTimeEquals(Data([1, 2, 3]), Data([1, 2, 4])))
        XCTAssertFalse(PINCredentialService.constantTimeEquals(Data([1, 2]), Data([1, 2, 3])))
    }
}

final class LockoutTests: XCTestCase {
    let hasher = FakeHasher()
    let t0 = Date(timeIntervalSince1970: 1_800_000_000)

    func testEscalatingLockoutAfterRepeatedWrongPINs() throws {
        let c = try PINCredentialService.makeCredential(pin: "2580", hasher: hasher)
        var state = PINAttemptState()
        for i in 1...4 {
            XCTAssertEqual(try PINGate.check(pin: "0001", credential: c, hasher: hasher, state: &state, now: t0),
                           .wrongPIN(attemptsBeforeLockout: 5 - i))
        }
        XCTAssertEqual(try PINGate.check(pin: "0001", credential: c, hasher: hasher, state: &state, now: t0), .lockedOut(seconds: 30))
        // Even the correct PIN is refused during a lockout.
        XCTAssertEqual(try PINGate.check(pin: "2580", credential: c, hasher: hasher, state: &state, now: t0.addingTimeInterval(10)), .lockedOut(seconds: 20))
        // After it expires, another wrong PIN escalates to 1 minute.
        XCTAssertEqual(try PINGate.check(pin: "0001", credential: c, hasher: hasher, state: &state, now: t0.addingTimeInterval(31)), .lockedOut(seconds: 60))
        XCTAssertEqual(state.consecutiveFailures, 6)
        // Correct PIN after expiry unlocks and resets.
        XCTAssertEqual(try PINGate.check(pin: "2580", credential: c, hasher: hasher, state: &state, now: t0.addingTimeInterval(100)), .success)
        XCTAssertEqual(state, PINAttemptState())
    }

    func testLockoutSchedule() {
        XCTAssertEqual((1...10).map { PINAttemptState.lockoutDuration(afterFailures: $0) }, [0, 0, 0, 0, 30, 60, 300, 900, 3600, 3600])
    }

    func testAttemptStateSurvivesEncoding() throws {
        var s = PINAttemptState()
        s.recordFailure(now: t0)
        XCTAssertEqual(try JSONDecoder().decode(PINAttemptState.self, from: JSONEncoder().encode(s)), s)
    }
}

final class AppLockPolicyTests: XCTestCase {
    let t0 = Date(timeIntervalSince1970: 1_800_000_000)

    func testAutoLockOnReturn() {
        XCTAssertTrue(AppLockPolicy(autoLock: .immediately).shouldLockOnReturn(backgroundedAt: t0, now: t0.addingTimeInterval(1)))
        let p = AppLockPolicy(autoLock: .minute1)
        XCTAssertFalse(p.shouldLockOnReturn(backgroundedAt: t0, now: t0.addingTimeInterval(59)))
        XCTAssertTrue(p.shouldLockOnReturn(backgroundedAt: t0, now: t0.addingTimeInterval(60)))
        XCTAssertTrue(p.shouldLockOnReturn(backgroundedAt: nil, now: t0), "cold start always locks")
        XCTAssertTrue(p.shouldLockOnReturn(backgroundedAt: t0, now: t0.addingTimeInterval(-5)), "clock moved back locks")
    }

    func testInactivityTimeout() {
        let p = AppLockPolicy(inactivityTimeout: 300)
        XCTAssertFalse(p.shouldLockForInactivity(lastInteraction: t0, now: t0.addingTimeInterval(299)))
        XCTAssertTrue(p.shouldLockForInactivity(lastInteraction: t0, now: t0.addingTimeInterval(300)))
        XCTAssertFalse(AppLockPolicy(inactivityTimeout: nil).shouldLockForInactivity(lastInteraction: t0, now: t0.addingTimeInterval(99_999)))
    }

    func testPrivacyRevealIsClamped() {
        XCTAssertEqual(PrivacyOptions(revealSeconds: 0).revealSeconds, 1)
        XCTAssertEqual(PrivacyOptions(revealSeconds: 500).revealSeconds, 60)
    }
}

final class SetupWizardTests: XCTestCase {
    func testPINIsRequiredAndOtherStepsAreSkippable() throws {
        var w = SetupWizardState()
        XCTAssertEqual(w.position.total, 12)
        XCTAssertThrowsError(try w.skip()) { XCTAssertEqual($0 as? SetupWizardState.WizardError, .cannotSkipRequiredStep(.createPIN)) }
        XCTAssertThrowsError(try w.go(to: .dashboard))
        w.complete()
        XCTAssertEqual(w.current, .enableFaceID)
        for _ in 0..<11 { try w.skip() }
        XCTAssertTrue(w.isFinished)
        XCTAssertEqual(w.skippedSteps.count, 11)
    }

    func testUnavailableFaceIDIsHidden() {
        var w = SetupWizardState(unavailable: [.enableFaceID])
        XCTAssertEqual(w.position.total, 11)
        w.complete()
        XCTAssertEqual(w.current, .profile)
        XCTAssertEqual(w.position.index, 2)
    }

    func testBackAndResume() throws {
        var w = SetupWizardState()
        w.complete(); try w.skip(); w.complete() // PIN, Face ID skipped, profile done
        XCTAssertEqual(w.current, .financialPreferences)
        w.back(); w.back()
        XCTAssertEqual(w.current, .enableFaceID)
        w.complete() // change mind: enable Face ID
        XCTAssertEqual(w.current, .financialPreferences, "jumps to the next unanswered step")
        let restored = try JSONDecoder().decode(SetupWizardState.self, from: JSONEncoder().encode(w))
        XCTAssertEqual(restored, w)
    }
}
