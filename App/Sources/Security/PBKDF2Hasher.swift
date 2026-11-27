import Foundation
import CommonCrypto
import Security
import MyFinanceCore

/// PBKDF2-HMAC-SHA256 from Apple's CommonCrypto. 32-byte output, 16-byte random salt.
struct PBKDF2Hasher: PINHasher {
    let algorithm = "pbkdf2-sha256"

    enum HasherError: Error { case derivationFailed(Int32), randomFailed(OSStatus) }

    func derive(pin: String, salt: Data, iterations: Int) throws -> Data {
        let password = Array(pin.utf8)
        var derived = [UInt8](repeating: 0, count: 32)
        let status = salt.withUnsafeBytes { saltPtr in
            password.withUnsafeBufferPointer { pwPtr in
                pwPtr.baseAddress!.withMemoryRebound(to: Int8.self, capacity: password.count) { pw in
                    CCKeyDerivationPBKDF(CCPBKDFAlgorithm(kCCPBKDF2), pw, password.count,
                                         saltPtr.bindMemory(to: UInt8.self).baseAddress, salt.count,
                                         CCPseudoRandomAlgorithm(kCCPRFHmacAlgSHA256), UInt32(iterations),
                                         &derived, derived.count)
                }
            }
        }
        guard status == kCCSuccess else { throw HasherError.derivationFailed(status) }
        return Data(derived)
    }

    func randomSalt() throws -> Data {
        var bytes = [UInt8](repeating: 0, count: 16)
        let status = SecRandomCopyBytes(kSecRandomDefault, bytes.count, &bytes)
        guard status == errSecSuccess else { throw HasherError.randomFailed(status) }
        return Data(bytes)
    }
}
