import XCTest
import MyFinanceCore
@testable import MyFinance

final class PBKDF2HasherTests: XCTestCase {
    /// Published PBKDF2-HMAC-SHA256 test vectors.
    func testKnownAnswerVectors() throws {
        let h = PBKDF2Hasher()
        let salt = Data("salt".utf8)
        XCTAssertEqual(try h.derive(pin: "password", salt: salt, iterations: 1).hex,
                       "120fb6cffcf8b32c43e7225256c4f837a86548c92ccc35480805987cb70be17b")
        XCTAssertEqual(try h.derive(pin: "password", salt: salt, iterations: 2).hex,
                       "ae4d0c95af6b46d32d0adff928f06dd02a303f8ef3c251dfd6e2d85a95474c43")
    }

    func testRandomSaltsDiffer() throws {
        let h = PBKDF2Hasher()
        XCTAssertNotEqual(try h.randomSalt(), try h.randomSalt())
    }

    func testRealCredentialRoundTrip() throws {
        let h = PBKDF2Hasher()
        let c = try PINCredentialService.makeCredential(pin: "2580", hasher: h, iterations: 1_000)
        XCTAssertTrue(try PINCredentialService.verify(pin: "2580", against: c, hasher: h))
        XCTAssertFalse(try PINCredentialService.verify(pin: "2581", against: c, hasher: h))
    }
}

final class KeychainTests: XCTestCase {
    func testSetReadDelete() throws {
        let key = "test.\(UUID().uuidString)"
        try Keychain.set(Data([1, 2, 3]), for: key)
        XCTAssertEqual(try Keychain.data(for: key), Data([1, 2, 3]))
        try Keychain.set(Data([4]), for: key)
        XCTAssertEqual(try Keychain.data(for: key), Data([4]))
        try Keychain.delete(key)
        XCTAssertNil(try Keychain.data(for: key))
    }
}

private extension Data {
    var hex: String { map { String(format: "%02x", $0) }.joined() }
}
